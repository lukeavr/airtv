import type { LiveChannel, TwitchCard } from '../../../shared/internal';
import { liveChannels } from '../../../shared/twitch';
import { fetch } from './fetch';
import { log } from './log';
import type { ProfileStore } from './store';

const NAME = 'twitch';
const MOST = 2 * 1024 * 1024;
const SCOPE = 'user:read:follows';

interface Account {
  clientId: string;
  access: string;
  refresh: string;
  id: string;
  name: string;
}

interface Saved {
  opens: 'live' | 'app';
  app: string;
  account?: Account;
}

export class TwitchSignInError extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'TwitchSignInError';
  }
}

/**
 * What a profile chose for Twitch on this TV, and its sign-in, which is only used to read which followed channels are live.
 * TwitchAccount.swift does the same on the Apple TV. The sign-in is never logged and never leaves the TV.
 */
export class TwitchAccount {
  private saved: Saved;
  /** A sign-in that waits for the code to be entered at Twitch. */
  private asking?: { clientId: string; device: string };
  private renewing?: Promise<void>;

  /** `stand` replaces Twitch's servers in the tests. */
  constructor(private store: ProfileStore, private changed: () => void, private stand?: string) {
    this.saved = store.saved.get(NAME) ?? { opens: 'live', app: '' };
  }

  get card(): Pick<TwitchCard, 'opens' | 'app' | 'account'> {
    const { opens, app, account } = this.saved;
    return { opens, app, account: account?.name };
  }

  /** What the button opens, and the ID of the app. */
  choose({ opens, app }: any): void {
    if (opens === 'live' || opens === 'app') this.saved.opens = opens;
    if (typeof app === 'string' && /^[\w.-]{0,100}$/.test(app)) this.saved.app = app;
    this.save();
  }

  /** Asks for a code to enter on a phone. */
  async start(clientId: string): Promise<{ code: string; address: string; wait: number }> {
    const { status, data } = await this.post('device', { client_id: clientId, scopes: SCOPE });
    if (status !== 200 || typeof data?.device_code !== 'string' || typeof data.user_code !== 'string') throw new TwitchSignInError(status < 500 ? 'CLIENT' : 'NO_ANSWER');
    this.asking = { clientId, device: data.device_code };
    return { code: data.user_code, address: 'twitch.tv/activate', wait: Math.max(1, Number(data.interval) || 5) };
  }

  /** Whether the code was entered. */
  async check(): Promise<{ isDone: boolean }> {
    const { asking } = this;
    if (!asking) throw new TwitchSignInError('EXPIRED');
    const { status, data } = await this.post('token', {
      client_id: asking.clientId, scopes: SCOPE, device_code: asking.device, grant_type: 'urn:ietf:params:oauth:grant-type:device_code',
    });
    if (status === 400 && data?.message === 'authorization_pending') return { isDone: false };
    // Another code took its place meanwhile.
    if (this.asking !== asking) return { isDone: false };
    if (status !== 200 || !data?.access_token || !data.refresh_token) {
      if (status >= 500) return { isDone: false };
      this.asking = undefined;
      throw new TwitchSignInError('EXPIRED');
    }
    this.asking = undefined;
    const who = await this.request(`${this.stand ?? 'https://id.twitch.tv'}/oauth2/validate`, { Authorization: `OAuth ${data.access_token}` });
    if (who.status !== 200 || !who.data?.user_id) throw new TwitchSignInError('NO_ANSWER');
    this.saved.account = { clientId: asking.clientId, access: data.access_token, refresh: data.refresh_token, id: String(who.data.user_id), name: String(who.data.login) };
    log('Twitch: signed in');
    this.save();
    return { isDone: true };
  }

  signOut(): void {
    const { account } = this.saved;
    this.asking = undefined;
    if (!account) return;
    delete this.saved.account;
    this.save();
    void this.post('revoke', { client_id: account.clientId, token: account.access }).catch(() => {});
  }

  /** The followed channels that are live, with the most watched first. */
  async live(): Promise<{ live: LiveChannel[] }> {
    for (let tries = 0; tries < 2; tries += 1) {
      const { account } = this.saved;
      if (!account) throw new TwitchSignInError('SIGNED_OUT');
      const { access } = account;
      const { status, data } = await this.request(`${this.stand ?? 'https://api.twitch.tv'}/helix/streams/followed?first=100&user_id=${account.id}`, {
        Authorization: `Bearer ${access}`, 'Client-Id': account.clientId,
      });
      if (status === 200) return { live: liveChannels(data) };
      if (status !== 401) throw new TwitchSignInError('NO_ANSWER');
      // Each renewal can be used once, so two pages that ask at the same time share it.
      if (this.saved.account === account && account.access === access) await (this.renewing ??= this.renew(account).finally(() => (this.renewing = undefined)));
    }
    throw new TwitchSignInError('SIGNED_OUT');
  }

  private async renew(account: Account): Promise<void> {
    const { status, data } = await this.post('token', { client_id: account.clientId, grant_type: 'refresh_token', refresh_token: account.refresh });
    if (this.saved.account !== account) return;
    if (status === 400 || status === 401) {
      delete this.saved.account;
      log('Twitch: signed out');
      return this.save();
    }
    if (status !== 200 || !data?.access_token) throw new TwitchSignInError('NO_ANSWER');
    Object.assign(account, { access: data.access_token, refresh: data.refresh_token ?? account.refresh });
    this.save();
  }

  private save(): void {
    void this.store.save(NAME, this.saved);
    this.changed();
  }

  private post(path: string, fields: Record<string, string>): Promise<{ status: number; data?: any }> {
    const body = new URLSearchParams(fields).toString();
    return this.request(`${this.stand ?? 'https://id.twitch.tv'}/oauth2/${path}`, { 'Content-Type': 'application/x-www-form-urlencoded', 'Content-Length': String(Buffer.byteLength(body)) }, body);
  }

  private async request(address: string, headers: Record<string, string>, body?: string): Promise<{ status: number; data?: any }> {
    let reply;
    try {
      reply = await fetch(address, MOST, headers, body === undefined ? {} : { method: 'POST', body });
    } catch {
      throw new TwitchSignInError('NO_ANSWER');
    }
    try {
      return { status: reply.status, data: JSON.parse(reply.body.toString('utf8')) };
    } catch {
      return { status: reply.status };
    }
  }
}
