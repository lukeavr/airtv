import { fetch } from './fetch';
import { errorName, log } from './log';
import type { Store } from './store';

/** A movie, or the episodes in one file, by their numbers in The Movie Database. */
export interface Item {
  kind: 'movie' | 'show';
  number: number;
  season?: number;
  episodes: number[];
}

/** What plays at one moment. */
export interface Look {
  item: Item;
  position: number;
  duration: number;
  /** It counts as watched, so no place has to stay behind on Trakt. */
  watched: boolean;
}

interface Play {
  item: Item;
  /** Milliseconds since 1970. */
  time: number;
  duration: number;
  /** Marked as watched by hand: a play at `time`, whatever Trakt already has. */
  forced?: boolean;
}

/** The TV's own sign-in. The iPad or iPhone gets it from Trakt and passes it on. */
interface Account {
  clientId: string;
  access: string;
  /** Works only once. Each renewal brings the next one. */
  refresh: string;
  expires: number;
}

interface Saved {
  account?: Account;
  /** Plays that Trakt has not taken yet. */
  waiting: Play[];
}

const NAME = 'trakt';
/** The plays that wait at most. Marking a whole show adds many at once. */
const WAITING = 2000;
/** The marks of one show that are told together. */
const MARKS = 200;
const LOOK_EVERY = 2000;
/** After Trakt could not be reached. */
const TRY_AGAIN = 60000;
/** Trakt allows one change each second. */
const BETWEEN = 1100;
/** Seconds. A larger difference from what Trakt expects is a skip, or a long wait for the network. */
const DRIFT = 30;
const RENEW_BEFORE = 60 * 60 * 1000;
const DAY = 24 * 60 * 60 * 1000;
const REFUSED = [404, 409, 422];

const sleep = (time: number) => new Promise((resolve) => setTimeout(resolve, time));
const same = (a?: Item, b?: Item) => !!a && !!b && a.kind === b.kind && a.number === b.number && a.season === b.season && String(a.episodes) === String(b.episodes);

class TraktError extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'TraktError';
  }
}

/**
 * Tells Trakt what is watched on this TV: what plays now, where it was left, and what was finished.
 * Everything else, such as marks and what was watched elsewhere, goes through the iPad or iPhone.
 */
export class Trakt {
  private account?: Account;
  private waiting: Play[] = [];
  /** What Trakt shows as playing on this TV, and when it was told. */
  private shown?: { look: Look; time: number };
  /** The last place seen of what Trakt shows. */
  private last?: Look;
  /** A change counts when it is still there at the next look. */
  private isNew = false;
  private notBefore = 0;
  private isBusy = false;
  private timer: NodeJS.Timeout;

  /** `playing` gives what plays now, null when nothing does, and undefined while the TV is loading. */
  constructor(
    private store: Store,
    saved: Map<string, any>,
    private playing: () => Look | null | undefined,
    private changed: () => void,
    private auth = 'https://auth.trakt.tv',
    private api = 'https://api.trakt.tv',
    pace = LOOK_EVERY,
  ) {
    const old: Saved | undefined = saved.get(NAME);
    this.account = old?.account;
    this.waiting = old?.waiting ?? [];
    this.timer = setInterval(() => this.look(), pace);
  }

  /** Its profile was removed. */
  close(): void {
    clearInterval(this.timer);
  }

  get isSignedIn(): boolean {
    return !!this.account;
  }

  signIn(body: any): void {
    const { clientId, access, refresh, expiresIn } = body ?? {};
    if (![clientId, access, refresh].every((text) => typeof text === 'string' && text)) return this.signOut();
    this.account = { clientId, access, refresh, expires: Date.now() + (Number(expiresIn) || 0) * 1000 };
    this.notBefore = 0;
    log('Trakt: signed in');
    this.save();
    this.changed();
  }

  signOut(): void {
    const old = this.account;
    if (!old) return;
    this.account = undefined;
    this.waiting = [];
    this.shown = undefined;
    log('Trakt: signed out');
    this.save();
    this.changed();
    void this.request('POST', this.auth, 'oauth/revoke', { token: old.access, client_id: old.clientId }).catch(() => {});
  }

  /** Another device carries on with the video and tells Trakt itself, so nothing is said about the end here. */
  handedOver(): void {
    this.shown = undefined;
    this.isNew = false;
  }

  /** A video was finished on this TV. */
  finished(item: Item, time: number, duration: number): void {
    this.add([{ item, time, duration, forced: false }]);
  }

  /**
   * Videos were marked as watched by hand on this TV. Each is a play at that time even if Trakt has an older or a recent
   * one, because a mark by hand is a new play. The iPad or iPhone waits for this TV to tell it, so it is added once.
   */
  marked(plays: Omit<Play, 'forced'>[]): void {
    if (!this.account || !plays.length) return;
    // A mark replaces a play for the same item that has not been sent yet; the newest mark is the one that counts.
    this.waiting = this.waiting.filter((old) => !plays.some(({ item }) => same(old.item, item)));
    this.add(plays.map((play) => ({ ...play, forced: true })));
  }

  private add(plays: Play[]): void {
    if (!this.account) return;
    this.waiting = [...this.waiting, ...plays].slice(-WAITING);
    this.save();
    this.notBefore = 0;
  }

  // What plays now

  private look(): void {
    if (!this.account || this.isBusy || Date.now() < this.notBefore) return;
    const now = this.playing();
    if (now === undefined) return;
    const step = this.step(now);
    if (!step && !this.waiting.length) return;
    this.isBusy = true;
    this.work(step)
      .catch((error) => {
        this.notBefore = Date.now() + TRY_AGAIN;
        log(`Trakt: ${errorName(error)}`);
      })
      .then(() => (this.isBusy = false));
  }

  /** Trakt follows the time by itself, so it hears only about a start, a pause and a skip. */
  private step(now: Look | null): { path: 'start' | 'pause'; look: Look } | undefined {
    const { shown } = this;
    if (now && same(now.item, shown?.look.item)) this.last = now;
    const expected = shown ? shown.look.position + (Date.now() - shown.time) / 1000 : 0;
    const isSame = now && shown ? same(now.item, shown.look.item) && Math.abs(now.position - expected) <= DRIFT : !now && !shown;
    if (isSame || !this.isNew) {
      this.isNew = !isSame;
      return undefined;
    }
    if (shown && !same(now?.item, shown.look.item)) return { path: 'pause', look: this.last ?? shown.look };
    return now ? { path: 'start', look: now } : undefined;
  }

  private async work(step?: { path: 'start' | 'pause'; look: Look }): Promise<void> {
    if (step) {
      const { item, position, duration } = step.look;
      const progress = Math.round(Math.min(1, position / duration) * 10000) / 100;
      const title = { ids: { tmdb: item.number } };
      const body = item.kind === 'movie' ? { movie: title } : { show: title, episode: { season: item.season, number: item.episodes[0] } };
      const before = this.shown;
      // Noted before Trakt answers, because the video can be handed over in the meantime.
      const after = step.path === 'start' ? { look: step.look, time: Date.now() } : undefined;
      this.shown = after;
      this.last = after?.look;
      try {
        await this.call('POST', `scrobble/${step.path}`, { progress, ...body }, REFUSED);
      } catch (error) {
        if (this.shown === after) this.shown = before;
        throw error;
      }
      // After a pause, another video can follow at once.
      this.isNew = step.path === 'pause';
      if (step.path === 'pause' && step.look.watched) await this.removePlace(item);
    }
    while (this.waiting.length) {
      const [play] = this.waiting;
      if (play.forced && play.item.kind === 'show') {
        await this.tellMarks(play.item.number);
        continue;
      }
      const { item, time } = play;
      // A mark by hand is told at its own time, even when Trakt has an older or a near play.
      const missing = play.forced ? (item.kind === 'movie' ? [0] : item.episodes) : await this.missing(play);
      const watched_at = new Date(time).toISOString();
      const ids = { tmdb: item.number };
      if (missing.length) {
        const episodes = missing.map((number) => ({ number, watched_at }));
        await this.call('POST', 'sync/history', item.kind === 'movie' ? { movies: [{ ids, watched_at }] } : { shows: [{ ids, seasons: [{ number: item.season, episodes }] }] });
      }
      this.waiting = this.waiting.filter((other) => other !== play);
      this.save();
      log(`Trakt: ${missing.length ? 'a play was added' : 'a play was there already'}`);
    }
  }

  /** Tells all marks of one show at once, because Trakt takes only one change each second. */
  private async tellMarks(number: number): Promise<void> {
    const plays = this.waiting.filter(({ item, forced }) => forced && item.kind === 'show' && item.number === number).slice(0, MARKS);
    const seasons = new Map<number, { number: number; watched_at: string }[]>();
    for (const { item, time } of plays) {
      const episodes = item.episodes.map((episode) => ({ number: episode, watched_at: new Date(time).toISOString() }));
      seasons.set(item.season!, [...(seasons.get(item.season!) ?? []), ...episodes]);
    }
    const all = Array.from(seasons).map(([season, episodes]) => ({ number: season, episodes }));
    await this.call('POST', 'sync/history', { shows: [{ ids: { tmdb: number }, seasons: all }] });
    this.waiting = this.waiting.filter((play) => !plays.includes(play));
    this.save();
    log(`Trakt: ${plays.length === 1 ? 'a play was' : `${plays.length} plays were`} added`);
  }

  /** The episodes, or one entry for a movie, that Trakt has no play of at about this time. The iPad can have told it first. */
  private async missing({ item, time, duration }: Play): Promise<number[]> {
    const near = Math.max(duration / 2, 300) * 1000;
    const from = new Date(time - DAY).toISOString().slice(0, 10);
    const plays = await this.list('sync/history', item, `?start_at=${from}&limit=250`);
    const found = plays.filter((play) => Math.abs(Date.parse(play.watched_at) - time) < near);
    if (item.kind === 'movie') return found.length ? [] : [0];
    return item.episodes.filter((number) => !found.some((play) => play.episode?.number === number));
  }

  private async removePlace(item: Item): Promise<void> {
    const places = await this.list('sync/playback', item, '');
    for (const place of places) await this.call('DELETE', `sync/playback/${place.id}`, undefined, REFUSED);
  }

  /** What Trakt has of this movie, or of this season. */
  private async list(path: string, item: Item, query: string): Promise<any[]> {
    const all = await this.call('GET', `${path}/${item.kind === 'movie' ? 'movies' : 'episodes'}${query}`);
    if (!Array.isArray(all)) throw new TraktError('BAD_REPLY');
    return all.filter((entry) =>
      item.kind === 'movie'
        ? entry?.movie?.ids?.tmdb === item.number
        : entry?.show?.ids?.tmdb === item.number && entry.episode?.season === item.season && item.episodes.includes(entry.episode?.number),
    );
  }

  // Calls

  private async call(method: string, path: string, body?: object, allowed: number[] = []): Promise<any> {
    const { account } = this;
    if (!account) throw new TraktError('SIGNED_OUT');
    if (account.expires - Date.now() < RENEW_BEFORE) await this.renew(account);
    let reply = await this.request(method, this.api, path, body);
    if (reply.status === 401) {
      await this.renew(account);
      reply = await this.request(method, this.api, path, body);
    }
    if (method !== 'GET') await sleep(BETWEEN);
    if ((reply.status < 200 || reply.status >= 300) && !allowed.includes(reply.status)) throw new TraktError(`HTTP_${reply.status}`);
    return reply.data;
  }

  private async renew(account: Account): Promise<void> {
    const { status, data } = await this.request('POST', this.auth, 'oauth/token', {
      refresh_token: account.refresh,
      client_id: account.clientId,
      redirect_uri: 'airtv://trakt',
      grant_type: 'refresh_token',
    });
    // It can have been replaced or signed out while Trakt answered.
    if (this.account !== account) throw new TraktError('CHANGED');
    if (status === 400 || status === 401) {
      this.account = undefined;
      this.save();
      this.changed();
      throw new TraktError('SIGNED_OUT');
    }
    if (status !== 200 || !data?.access_token || !data.refresh_token) throw new TraktError(`HTTP_${status}`);
    Object.assign(account, { access: data.access_token, refresh: data.refresh_token, expires: Date.now() + Number(data.expires_in) * 1000 });
    this.save();
  }

  private async request(method: string, base: string, path: string, body?: object): Promise<{ status: number; data?: any }> {
    const headers: Record<string, string> = { 'Content-Type': 'application/json', 'User-Agent': 'AirTV' };
    if (base === this.api && this.account) {
      Object.assign(headers, { 'trakt-api-version': '2', 'trakt-api-key': this.account.clientId, Authorization: `Bearer ${this.account.access}` });
    }
    const reply = await fetch(`${base}/${path}`, 4 * 1024 * 1024, headers, { method, body: body && JSON.stringify(body) });
    try {
      return { status: reply.status, data: JSON.parse(reply.body.toString('utf8')) };
    } catch {
      return { status: reply.status };
    }
  }

  private save(): void {
    const { account, waiting } = this;
    void this.store.save(NAME, { account, waiting });
  }
}
