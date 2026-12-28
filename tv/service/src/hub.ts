import { randomBytes, randomInt, timingSafeEqual } from 'crypto';
import https from 'https';
import WebSocket, { WebSocketServer } from 'ws';
import type { AppEvent, AppReport, LibrarySource, NextCard } from '../../../shared/internal';
import { type Appearance, type Envelope, type ErrorCode, type Handoff, IDLE, type LocalEntry, type Online, type PlaybackState, type PositionRecord, type Title, VERSION } from '../../../shared/protocol';
import { sha256 } from './certificate';
import { itemOf, type Library } from './library';
import { type LocalLibrary, MESSAGE_SIZE } from './local';
import { log } from './log';
import { type Positions, Viewing } from './positions';
import type { Config, Extras } from './store';
import type { Look, Trakt } from './trakt';
import { isLive, twitchChannel } from '../../../shared/twitch';
import { type Twitch, TwitchError } from './twitch';
import type { UpNext } from './upnext';

const PORTS = [8766, 8767, 8768, 8769, 8770];
const CODE_LIFE = 2 * 60 * 1000;
const CODE_TRIES = 5;
const MAX_DEVICES = 10;
const CHECK_EVERY = 10000;
const SAVE_EVERY = 5000;

interface Link {
  socket: WebSocket;
  deviceId?: string;
  missed: number;
  /** Add this to one of the device's times to get the TV's time. */
  offset: number;
}

interface Pairing {
  link: Link;
  deviceId: string;
  deviceName: string;
  code: string;
  tries: number;
  timer: NodeJS.Timeout;
}

/** Connects iPads and iPhones with the TV app, and remembers positions. */
export class Hub {
  port = 0;
  private links = new Set<Link>();
  private pairing?: Pairing;
  private app?: (event: AppEvent) => void;
  private visible = false;
  private state: PlaybackState = IDLE;
  private current?: Handoff;
  private viewing = new Viewing(false);
  private lastSaved = 0;
  /** The newest record of this viewing, once the video counts as watched. */
  private finished?: PositionRecord;
  /** The iPad or iPhone has taken this video back, or its play has been told. */
  private isTold = false;
  trakt?: Trakt;
  twitch?: Twitch;
  /** Goes up with every handoff and stop, so that a late answer from Twitch is ignored. */
  private asked = 0;
  /** The accent and wallpaper that a device sent last. */
  appearance?: Appearance;
  saveAppearance: (appearance: Appearance) => void = () => {};
  /** The online services that a device switched on or off last. */
  online?: Online;
  saveOnline: (online: Online) => void = () => {};

  constructor(
    private config: Config,
    private positions: Positions,
    private library: Library,
    private upNext: UpNext,
    private local: LocalLibrary,
    private storage: string,
    private appVersion: string,
    private saveConfig: () => void,
    private renamed: (name: string) => void,
  ) {}

  // Network

  async listen(): Promise<void> {
    const server = https.createServer({ key: this.config.key, cert: this.config.cert });
    for (const port of PORTS) {
      const free = await new Promise<boolean>((resolve, reject) => {
        const failed = (error: NodeJS.ErrnoException) => (error.code === 'EADDRINUSE' ? resolve(false) : reject(error));
        server.once('error', failed);
        server.listen(port, () => {
          server.removeListener('error', failed);
          resolve(true);
        });
      });
      if (!free) continue;
      this.port = port;
      break;
    }
    if (!this.port) throw Object.assign(new Error('no port'), { code: 'NO_PORT' });
    server.on('error', () => log('Server error'));
    new WebSocketServer({ server, path: '/v1', maxPayload: 1024 * 1024 }).on('connection', (socket) => this.accept(socket));
    setInterval(() => this.checkLinks(), CHECK_EVERY);
    log(`Listening on port ${this.port}`);
  }

  private accept(socket: WebSocket): void {
    const link: Link = { socket, missed: 0, offset: 0 };
    this.links.add(link);
    socket.on('pong', () => (link.missed = 0));
    socket.on('error', () => {});
    socket.on('close', () => {
      this.links.delete(link);
      if (this.pairing?.link === link) this.endPairing();
    });
    socket.on('message', (data) => {
      let message: Envelope;
      try {
        message = JSON.parse(data.toString());
      } catch {
        return this.refuse(link, 'badMessage');
      }
      if (!message || typeof message.type !== 'string') return this.refuse(link, 'badMessage');
      if (message.v !== VERSION) return this.refuse(link, 'version', message.id);
      this.receive(link, message.type, message.body ?? {}, message.id);
    });
  }

  private checkLinks(): void {
    for (const link of this.links) {
      if (link.missed >= 2) link.socket.terminate();
      else {
        link.missed += 1;
        link.socket.ping();
      }
    }
  }

  private send(link: Link, type: string, body: object, id = randomBytes(6).toString('hex')): void {
    if (link.socket.readyState === WebSocket.OPEN) link.socket.send(JSON.stringify({ v: VERSION, type, id, body }));
  }

  private refuse(link: Link, code: ErrorCode, id?: string): void {
    log(`Refused: ${code}`);
    this.send(link, 'error', { code }, id);
    link.socket.close();
  }

  private broadcast(type: string, body: object, except?: Link): void {
    for (const link of this.links) if (link.deviceId && link !== except) this.send(link, type, body);
  }

  // Messages from an iPad or iPhone

  private receive(link: Link, type: string, body: any, id: string): void {
    if (type === 'pair.start') return this.startPairing(link, body, id);
    if (type === 'pair.code') return this.checkCode(link, body, id);
    if (type === 'hello') return this.welcome(link, body, id);
    if (!link.deviceId) return this.refuse(link, 'notPaired', id);
    switch (type) {
      case 'key.set':
        this.config.torboxKey = String(body.torboxKey ?? '');
        this.saveConfig();
        this.sendSnapshot();
        return;
      case 'handoff':
        return this.handOff(link, body, id);
      case 'control':
        if (body.action === 'stop') this.asked += 1;
        if (body.action === 'stop' && body.value === 'moved') {
          // The iPad carries on with this video, so its end is told from there.
          this.isTold = true;
          this.trakt?.handedOver();
        }
        if (this.appOpen) this.app?.({ event: 'control', control: body });
        return;
      case 'trakt.set':
        return this.trakt?.signIn(body);
      case 'stremio.set':
        return this.setStremio(body.addons);
      case 'look.set':
        return this.setAppearance(body);
      case 'online.set':
        return this.setOnline(body);
      case 'library':
        if (this.library.receive(link, body)) this.sendSnapshot();
        return;
      case 'upnext':
        if (!this.upNext.merge(body)) return;
        this.sendSnapshot();
        return this.broadcast('upnext', this.upNext.list, link);
      case 'local':
        return this.receiveLocal(link, body.entries);
      case 'positions':
        return this.receivePositions(link, body.records);
      case 'tv.rename':
        this.rename(String(body.tvName ?? ''));
        return;
      case 'device.forget':
        return this.forget(link);
    }
  }

  private welcome(link: Link, body: any, id: string): void {
    const device = this.config.devices.find((known) => known.id === body.deviceId);
    const given = Buffer.from(sha256(String(body.secret ?? '')));
    if (!device || !timingSafeEqual(given, Buffer.from(device.secretHash))) return this.refuse(link, 'notPaired', id);
    link.deviceId = device.id;
    link.offset = Number.isFinite(body.time) ? Date.now() - body.time : 0;
    this.send(
      link,
      'welcome',
      {
        tvName: this.config.tvName,
        appVersion: this.appVersion,
        time: Date.now(),
        state: this.state,
        appOpen: this.appOpen,
        hasKey: this.config.torboxKey !== '',
        storage: this.storage,
        library: this.library.version,
        trakt: this.trakt?.isSignedIn ?? false,
        stremio: this.config.stremio ?? [],
        look: this.appearance?.changed ?? 0,
      },
      id,
    );
    this.sendPositions(link, this.positions.receivedSince(Number(body.lastSync) || 0));
    if (this.upNext.list.read) this.send(link, 'upnext', this.upNext.list);
    this.sendLocal(link, this.local.all);
  }

  // The local library

  private sendLocal(link: Link, entries: LocalEntry[]): void {
    const own = entries.map((entry) => ({ ...entry, changed: entry.changed - link.offset }));
    for (let start = 0; start < own.length; start += MESSAGE_SIZE) this.send(link, 'local', { entries: own.slice(start, start + MESSAGE_SIZE) });
  }

  private receiveLocal(link: Link, entries: unknown): void {
    if (!Array.isArray(entries)) return;
    const shifted = entries.slice(0, MESSAGE_SIZE).map((entry) => ({ ...entry, changed: Math.min(entry?.changed + link.offset, Date.now()) }));
    this.localChanged(this.local.merge(shifted), link);
  }

  /** Draws the library again, and tells every device what was new. */
  private localChanged(entries: LocalEntry[], except?: Link): void {
    if (!entries.length) return;
    this.sendSnapshot();
    for (const link of this.links) if (link.deviceId && link !== except) this.sendLocal(link, entries);
  }

  /** Adds a title to the local library on this TV, or removes it. */
  keep(title: Title, isIn: boolean): void {
    this.localChanged(this.local.set(title, isIn));
  }

  /** What the filters need, once it has been looked up. */
  learn(id: string, details: Partial<Title>): void {
    this.localChanged(this.local.learn(id, details));
  }

  /** Chooses the library that this TV shows. */
  showLibrary(source: LibrarySource): void {
    this.local.show(source);
    this.sendSnapshot();
  }

  /** Takes the look of a device, unless another device's look was changed later. */
  private setAppearance({ accent, onAccent, picture, art, changed }: any): void {
    const isColour = (value: unknown) => typeof value === 'string' && /^#[0-9a-f]{6}$/i.test(value);
    if (!isColour(accent) || !isColour(onAccent) || !Number.isFinite(changed) || changed <= (this.appearance?.changed ?? 0)) return;
    // It ends up in the app's styles, so nothing but Base64 is taken.
    const isPicture = typeof picture === 'string' && /^[A-Za-z0-9+/]*={0,2}$/.test(picture);
    this.appearance = { accent, onAccent, picture: isPicture ? picture : '', art: art !== false, changed };
    this.saveAppearance(this.appearance);
    this.sendAppearance();
  }

  /** Shows or hides the YouTube button, unless another device chose later. */
  private setOnline({ youTube, changed }: any): void {
    if (typeof youTube !== 'boolean' || !Number.isFinite(changed) || changed <= (this.online?.changed ?? 0)) return;
    this.online = { youTube, changed };
    this.saveOnline(this.online);
    this.sendSnapshot();
  }

  private sendAppearance(): void {
    if (this.appearance) this.app?.({ event: 'look', look: this.appearance });
  }

  private handOff(link: Link, body: Handoff, id: string): void {
    if (!this.app || !this.appOpen) return this.send(link, 'failed', { file: body.file, reason: 'appClosed' }, id);
    const asked = ++this.asked;
    const channel = twitchChannel(body.file);
    if (channel) return void this.handOffChannel(body, channel, asked);
    this.rememberSource(body);
    this.start(body);
    this.app({ event: 'handoff', handoff: body });
  }

  /** A live channel comes without a link, because Twitch gives each device its own. */
  private async handOffChannel(body: Handoff, channel: string, asked: number): Promise<void> {
    try {
      const link = await this.twitch!.address(channel);
      if (asked !== this.asked || !this.app) return;
      const handoff: Handoff = { ...body, link, position: 0, duration: 0, playAt: undefined };
      this.start(handoff);
      this.app({ event: 'handoff', handoff });
    } catch (error) {
      if (asked !== this.asked) return;
      log(`Twitch: ${error instanceof TwitchError ? error.code : 'error'}`);
      this.broadcast('failed', { file: body.file, reason: error instanceof TwitchError ? error.reason : 'twitch' });
    }
  }

  /** Keeps where a video that is not in the library came from, so that its skip times and next episode can be found. */
  private rememberSource(video: Handoff): void {
    if (!video.source) return;
    const sources = this.config.sources ?? {};
    if (JSON.stringify(sources[video.file]) === JSON.stringify(video.source)) return;
    this.config.sources = { ...sources, [video.file]: video.source };
    this.saveConfig();
  }

  // Positions

  private sendPositions(link: Link, records: PositionRecord[]): void {
    const own = records.map((record) => ({ ...record, changed: record.changed - link.offset }));
    this.send(link, 'positions', { records: own });
  }

  private receivePositions(link: Link, records: unknown): void {
    if (!Array.isArray(records)) return;
    const accepted = records
      .slice(0, 500)
      .filter((record) => record && typeof record.file === 'string' && Number.isFinite(record.position) && Number.isFinite(record.changed))
      .map((record) => ({ ...record, changed: Math.min(record.changed + link.offset, Date.now()) }))
      .filter((record) => this.positions.put(record));
    if (!accepted.length) return;
    this.sendSnapshot();
    for (const other of this.links) if (other.deviceId && other !== link) this.sendPositions(other, accepted);
  }

  /** Leaves a show out of Continue Watching, on every device, until another episode of it is played. */
  hideNext(show: number): void {
    if (!this.upNext.hide(show)) return;
    this.sendSnapshot();
    this.broadcast('upnext', this.upNext.list);
  }

  /** The next episodes for Continue Watching, with the addon that each show came from last. */
  private nextCards(): NextCard[] | undefined {
    const sources = Object.entries(this.config.sources ?? {})
      .map(([file, source]) => ({ item: itemOf(source), provider: source.provider, record: this.positions.get(file) }))
      .sort((a, b) => (b.record?.changed ?? 0) - (a.record?.changed ?? 0));
    return this.upNext.shown
      // The library says so for its own videos. Trakt hears of an episode a moment after it was finished here.
      ?.filter(({ show, season, episode, time }) => !sources.some(({ item, record }) =>
        item?.kind === 'show' && item.number === show && item.season === season && item.episodes[0] === episode && !!record?.watched && record.changed > time))
      .map((next) => ({ ...next, provider: sources.find(({ item, provider }) => provider && item?.kind === 'show' && item.number === next.show)?.provider }));
  }

  mark(files: { file: string; title: string; folder: string }[], watched: boolean): void {
    const start = Date.now() - files.length;
    const records = files.map(({ file, title, folder }, index) => {
      const old = this.positions.get(file);
      const changed = Math.max(start + index + 1, (old?.changed ?? 0) + 1);
      return { file, title, folder, position: 0, duration: old?.duration ?? 0, watched, marked: watched ? true : undefined, changed, device: this.config.tvName };
    });
    const accepted = records.filter((record) => this.positions.put(record));
    if (!accepted.length) return;
    // A mark by hand on the TV is a play in the TV's own Trakt account, at the time it was marked, also for a video
    // that came from an addon and is not in the library. The iPad or iPhone waits for the TV to tell it.
    // Nothing is sent when it was not accepted above, when it is unwatched, or when the TV is not signed in to Trakt.
    if (watched && this.trakt?.isSignedIn) {
      for (const record of accepted) {
        const item = this.library.item(record.file) ?? itemOf(this.config.sources?.[record.file]);
        if (item) this.trakt.marked(item, record.changed, record.duration);
        if (this.current?.file === record.file) this.isTold = true;
      }
    }
    this.sendSnapshot();
    for (const link of this.links) if (link.deviceId) this.sendPositions(link, accepted);
  }

  private savePosition(): void {
    const { state, current } = this;
    // A live channel has no place to go back to.
    if (isLive(current?.file)) return;
    if (!current || !state.file || state.file !== current.file || state.position <= 0) return;
    if (state.status === 'loading' || state.status === 'error' || state.status === 'idle') return;
    this.lastSaved = Date.now();
    const duration = state.duration || current.duration;
    if (state.status === 'ended') this.viewing.watched = true;
    else if (this.viewing.keepsRecord(state.position, duration)) return;
    const { watched } = this.viewing;
    const extras: Extras = {
      audio: state.audio,
      subtitle: state.subtitle,
      tracks: state.tracks,
      srt: current.srt ?? [],
      next: current.next ?? [],
    };
    const { file, title, folder } = current;
    const record = { file, title, folder, position: state.position, duration, watched, changed: Date.now(), device: this.config.tvName };
    this.finished = watched ? record : undefined;
    if (!watched) this.isTold = false;
    if (this.positions.put(record, extras)) for (const link of this.links) if (link.deviceId) this.sendPositions(link, [record]);
  }

  /** Tells Trakt once about a video that was finished here. */
  private tellFinished(): void {
    const { finished } = this;
    if (!finished || this.isTold) return;
    this.isTold = true;
    const item = this.library.item(finished.file);
    if (item) this.trakt?.finished(item, finished.changed, finished.duration);
  }

  /** What Trakt can show as playing: null when nothing plays, and undefined while that is not clear. */
  look(): Look | null | undefined {
    const { state, current } = this;
    if (state.status === 'loading' || state.status === 'buffering') return undefined;
    const duration = state.duration || current?.duration || 0;
    if (state.status !== 'playing' || !current || state.file !== current.file || !duration) return null;
    const item = this.library.item(current.file);
    return item && item.episodes.length < 2 ? { item, position: state.position, duration, watched: this.viewing.watched } : null;
  }

  /** Tells every device whether this TV is signed in to Trakt. */
  traktChanged(): void {
    this.broadcast('trakt', { signedIn: this.trakt?.isSignedIn ?? false });
  }

  /**
   * Asks every paired iPad or iPhone to refresh its library and Trakt history, and sends the TV app a fresh snapshot
   * so that it redraws at once, even before any device answers. Returns how many devices were asked.
   */
  askRefresh(): number {
    const links = Array.from(this.links).filter((link) => link.deviceId);
    if (links.length) this.broadcast('refresh', {});
    this.sendSnapshot();
    return links.length;
  }

  // Pairing

  private startPairing(link: Link, body: any, id: string): void {
    if (!this.appOpen) return this.send(link, 'error', { code: 'appClosed' }, id);
    this.endPairing();
    this.pairing = {
      link,
      deviceId: String(body.deviceId ?? '').slice(0, 100),
      deviceName: String(body.deviceName ?? '').slice(0, 60) || 'iPad',
      code: String(randomInt(0, 1000000)).padStart(6, '0'),
      tries: 0,
      timer: setTimeout(() => this.cancelPairing(), CODE_LIFE),
    };
    this.app?.({ event: 'pairing', code: this.pairing.code });
  }

  private checkCode(link: Link, body: any, id: string): void {
    const pairing = this.pairing;
    if (!pairing || pairing.link !== link) return this.send(link, 'error', { code: 'codeExpired' }, id);
    if (String(body.code) !== pairing.code) {
      pairing.tries += 1;
      if (pairing.tries >= CODE_TRIES) this.endPairing();
      return this.send(link, 'error', { code: this.pairing ? 'wrongCode' : 'codeExpired' }, id);
    }
    const secret = randomBytes(32).toString('hex');
    const others = this.config.devices.filter((device) => device.id !== pairing.deviceId);
    this.config.devices = [...others, { id: pairing.deviceId, name: pairing.deviceName, secretHash: sha256(secret) }].slice(-MAX_DEVICES);
    this.saveConfig();
    link.deviceId = pairing.deviceId;
    this.endPairing();
    this.send(link, 'pair.done', { tvId: this.config.tvId, tvName: this.config.tvName, secret }, id);
    log('Paired a device');
  }

  /** Called when the code runs out, or Cancel is pressed on the TV. */
  cancelPairing(): void {
    const link = this.pairing?.link;
    this.endPairing();
    if (link) this.send(link, 'error', { code: 'codeExpired' });
  }

  private endPairing(): void {
    if (!this.pairing) return;
    clearTimeout(this.pairing.timer);
    this.pairing = undefined;
    this.app?.({ event: 'pairing', code: null });
  }

  private forget(link: Link): void {
    this.config.devices = this.config.devices.filter((device) => device.id !== link.deviceId);
    if (!this.config.devices.length) {
      this.config.torboxKey = '';
      this.config.stremio = [];
      this.library.clear();
      this.local.clear();
      this.upNext.clear();
      this.trakt?.signOut();
    }
    this.saveConfig();
    this.sendSnapshot();
    const { deviceId } = link;
    for (const other of this.links) if (other.deviceId === deviceId) other.socket.close();
  }

  /** Keeps the Stremio addons the iPad or iPhone sent, so that the TV can look titles up by itself. */
  private setStremio(addons: unknown): void {
    if (!Array.isArray(addons)) return;
    this.config.stremio = addons
      .filter((addon) => addon && typeof addon.address === 'string' && typeof addon.name === 'string')
      .slice(0, 20)
      .map((addon) => ({ address: String(addon.address), name: String(addon.name).slice(0, 80) }));
    this.saveConfig();
    this.sendSnapshot();
  }

  private rename(name: string): void {
    const clean = name.trim().slice(0, 40);
    if (!clean) return;
    this.config.tvName = clean;
    this.saveConfig();
    this.renamed(clean);
    this.sendSnapshot();
  }

  // The TV app

  get appOpen(): boolean {
    return !!this.app && this.visible;
  }

  attachApp(send: (event: AppEvent) => void): void {
    this.app = send;
    this.sendAppearance();
    this.sendSnapshot();
    if (this.pairing) send({ event: 'pairing', code: this.pairing.code });
  }

  detachApp(send: (event: AppEvent) => void): void {
    if (this.app !== send) return;
    this.savePosition();
    this.tellFinished();
    this.app = undefined;
    this.visible = false;
    this.current = undefined;
    this.state = IDLE;
    this.cancelPairing();
    this.broadcast('state', this.state);
  }

  /** Remembers what the TV app is playing when it starts a video by itself. */
  playing(handoff: Handoff): void {
    this.rememberSource(handoff);
    this.start(handoff);
  }

  private start(video: Handoff): void {
    this.savePosition();
    this.tellFinished();
    this.finished = undefined;
    this.isTold = false;
    this.current = video;
    this.viewing = new Viewing(this.positions.get(video.file)?.watched ?? false);
  }

  report(report: AppReport): void {
    this.visible = report.visible;
    const before = this.state;
    const next = report.state;
    const changedVideo = before.file !== next.file;
    // Going back to Ready clears the video, so its last position is saved first.
    if (changedVideo || next.status === 'idle') this.savePosition();
    if (changedVideo || next.status === 'idle') this.tellFinished();
    this.state = next;
    if (next.status === 'playing' && next.file === this.current?.file) this.viewing.moved(next.position, next.duration || this.current?.duration || 0);
    if (next.status !== before.status || Date.now() - this.lastSaved >= SAVE_EVERY) this.savePosition();
    if (next.status === 'ended') this.tellFinished();
    if (next.status !== before.status && (next.status === 'idle' || next.status === 'ended')) this.sendSnapshot();
    this.broadcast('state', next);
    if (report.started) this.broadcast('started', report.started);
    if (report.failed) this.broadcast('failed', report.failed);
  }

  private sendSnapshot(): void {
    const upNext = this.nextCards();
    this.app?.({
      event: 'snapshot',
      tvName: this.config.tvName,
      cards: this.positions.continueWatching(!!upNext),
      hasKey: this.config.torboxKey !== '',
      library: this.library.version,
      local: this.local.version,
      stremio: this.config.stremio ?? [],
      upNext,
      youTube: this.online?.youTube ?? false,
    });
  }
}
