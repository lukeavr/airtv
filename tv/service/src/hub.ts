import { randomBytes, randomInt, timingSafeEqual } from 'crypto';
import https from 'https';
import WebSocket, { WebSocketServer } from 'ws';
import type { AppEvent, AppReport, LibrarySource, NextCard } from '../../../shared/internal';
import { type AddonEntry, type Envelope, type ErrorCode, type Handoff, IDLE, type LocalEntry, type PlaybackState, type PositionRecord, type StreamSource, type Title, VERSION } from '../../../shared/protocol';
import { sha256 } from './certificate';
import { cleanName, type Home, MAX_PROFILES, newGroup, newProfile } from './home';
import { itemOf } from './library';
import { MESSAGE_SIZE } from './local';
import { log } from './log';
import { type Positions, Viewing } from './positions';
import { type Config, type Device, type Extras, FIRST, type StoredProfile } from './store';
import type { Item, Look } from './trakt';
import { linkedItem } from '../../../shared/streams';
import { isLive, twitchChannel } from '../../../shared/twitch';
import { type Twitch, TwitchError } from './twitch';

const PORTS = [8766, 8767, 8768, 8769, 8770];
const CODE_LIFE = 2 * 60 * 1000;
const CODE_TRIES = 5;
const MAX_DEVICES = 20;
const CHECK_EVERY = 10000;
const SAVE_EVERY = 5000;
/** The addon links that are kept, for the titles that were watched last. */
const LINKS = 100;

/** The movie or episode that plays through an addon's own link, or was marked without a file. Its ID says which one it is. */
function linked(file: string): Item | undefined {
  const item = linkedItem(file);
  return item && { kind: item.kind, number: item.number, season: item.season, episodes: item.kind === 'show' ? [item.episode!] : [] };
}

/** Forgets the addon links of titles that were watched long ago, so that the settings stay small. */
function keepNewest(sources: Record<string, StreamSource>, current: string, positions: Positions): Record<string, StreamSource> {
  const links = Object.keys(sources).filter((file) => sources[file].link && file !== current);
  if (links.length < LINKS) return sources;
  const time = (file: string) => positions.get(file)?.changed ?? 0;
  const old = new Set(links.sort((a, b) => time(b) - time(a)).slice(LINKS - 1));
  return Object.fromEntries(Object.entries(sources).filter(([file]) => !old.has(file)));
}

interface Link {
  socket: WebSocket;
  deviceId?: string;
  /** Its profile. Left out until one is chosen: nothing is shared with the device before that. */
  home?: Home;
  /** Its profile has changed, so it has to connect again. Whatever it still sends belongs to the old one. */
  isOver?: boolean;
  /** What it was told last about another profile's video. */
  busy?: string;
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

/** Connects iPads and iPhones with the TV app, and remembers positions, for each profile by itself. */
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
  twitch?: Twitch;
  /** Goes up with every handoff and stop, so that a late answer from Twitch is ignored. */
  private asked = 0;
  private homes: Home[];
  /** The profile that is on the screen. What plays belongs to it. */
  home: Home;

  constructor(
    private config: Config,
    private open: (profile: StoredProfile) => Home,
    private storage: string,
    private appVersion: string,
    private saveConfig: () => void,
    private renamed: (name: string) => void,
  ) {
    if (!config.profiles?.length) {
      config.profiles = [newProfile([], '', FIRST)];
      saveConfig();
    }
    this.homes = config.profiles.map(open);
    this.home = this.homes.find(({ profile }) => profile.id === config.active) ?? this.homes[0];
  }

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
      if (!link.isOver) this.receive(link, message.type, message.body ?? {}, message.id);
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

  /** The connected devices of a profile. */
  private devices(home: Home, except?: Link): Link[] {
    return Array.from(this.links).filter((link) => link.deviceId && !link.isOver && link.home === home && link !== except);
  }

  private broadcast(home: Home, type: string, body: object, except?: Link): void {
    for (const link of this.devices(home, except)) this.send(link, type, body);
  }

  /** The devices of other profiles only hear that the TV is in use, and by whom. */
  private stateFor(home?: Home): PlaybackState {
    if (home === this.home) return this.state;
    return this.isBusy ? { ...IDLE, busy: this.home.profile.name } : IDLE;
  }

  private get isBusy(): boolean {
    return !['idle', 'ended', 'error'].includes(this.state.status);
  }

  private sendState(): void {
    for (const link of this.links) {
      if (!link.deviceId || link.isOver) continue;
      const state = this.stateFor(link.home);
      if (link.home !== this.home && link.busy === (state.busy ?? '')) continue;
      link.busy = link.home === this.home ? undefined : state.busy ?? '';
      this.send(link, 'state', state);
    }
  }

  // Messages from an iPad or iPhone

  private receive(link: Link, type: string, body: any, id: string): void {
    if (type === 'pair.start') return this.startPairing(link, body, id);
    if (type === 'pair.code') return this.checkCode(link, body, id);
    if (type === 'hello') return this.welcome(link, body, id);
    if (!link.deviceId) return this.refuse(link, 'notPaired', id);
    if (type === 'profile.set') return this.chooseFor(link, body, id);
    if (type === 'device.forget') return this.forget(link.deviceId, link.home);
    const { home } = link;
    if (!home) {
      if (type === 'handoff') this.send(link, 'failed', { file: body.file, reason: 'noProfile' }, id);
      return;
    }
    switch (type) {
      case 'key.set':
        home.settings.torboxKey = String(body.torboxKey ?? '');
        home.saveSettings();
        return this.sendSnapshot(home);
      case 'handoff':
        return this.handOff(link, home, body, id);
      case 'control':
        // What plays belongs to another profile.
        if (home !== this.home) return;
        if (body.action === 'stop') this.asked += 1;
        if (body.action === 'stop' && body.value === 'moved') {
          // The iPad carries on with this video, so its end is told from there.
          this.isTold = true;
          home.trakt?.handedOver();
        }
        if (this.appOpen) this.app?.({ event: 'control', control: body });
        return;
      case 'trakt.set':
        return home.trakt?.signIn(body);
      case 'stremio.set':
        return this.addonsChanged(home, home.addons.mergeOld(Array.isArray(body.addons) ? body.addons.slice(0, 20) : []), link);
      case 'addons':
        return this.receiveAddons(link, home, body.entries);
      case 'look.set':
        return this.setAppearance(home, body);
      case 'online.set':
        return this.setOnline(home, body);
      case 'library':
        if (home.library.receive(link, body)) this.sendSnapshot(home);
        return;
      case 'upnext':
        if (!home.upNext.merge(body)) return;
        this.sendSnapshot(home);
        return this.broadcast(home, 'upnext', home.upNext.list, link);
      case 'local':
        return this.receiveLocal(link, home, body.entries);
      case 'positions':
        return this.receivePositions(link, home, body.records);
      case 'tv.rename':
        this.rename(String(body.tvName ?? ''));
        return;
    }
  }

  private welcome(link: Link, body: any, id: string): void {
    const device = this.config.devices.find((known) => known.id === body.deviceId);
    const given = Buffer.from(sha256(String(body.secret ?? '')));
    if (!device || !timingSafeEqual(given, Buffer.from(device.secretHash))) return this.refuse(link, 'notPaired', id);
    link.deviceId = device.id;
    link.offset = Number.isFinite(body.time) ? Date.now() - body.time : 0;
    const home = this.homeOf(device);
    link.home = home;
    const state = this.stateFor(home);
    link.busy = home === this.home ? undefined : state.busy ?? '';
    this.send(
      link,
      'welcome',
      {
        tvName: this.config.tvName,
        appVersion: this.appVersion,
        time: Date.now(),
        state,
        appOpen: this.appOpen,
        storage: this.storage,
        // Without a profile, nothing is asked from the device yet.
        hasKey: !home || home.settings.torboxKey !== '',
        library: home?.library.version ?? '',
        trakt: home?.trakt?.isSignedIn ?? false,
        stremio: home?.settings.stremio ?? [],
        sharesAddons: true,
        look: home?.appearance?.changed ?? 0,
        ...this.profilesFor(home),
      },
      id,
    );
    if (!home) return;
    this.sendPositions(link, home.positions.receivedSince(Number(body.lastSync) || 0));
    if (home.upNext.list.read) this.send(link, 'upnext', home.upNext.list);
    this.sendLocal(link, home.local.all);
    this.sendAddons(link, home.addons.all);
  }

  // Profiles

  private homeOf(device: Device): Home | undefined {
    return this.homes.find(({ profile }) => profile.id === (device.profile ?? FIRST));
  }

  private profilesFor(home?: Home): object {
    return { profiles: this.homes.map(({ card }) => card), profile: home?.card, group: home?.profile.group };
  }

  /** After a change to the names, the number of profiles or a key. */
  private profilesChanged(): void {
    this.config.profiles = this.homes.map(({ profile }) => profile);
    this.config.active = this.home.profile.id;
    this.saveConfig();
    this.sendSnapshot();
    for (const link of this.links) if (link.deviceId && !link.isOver) this.send(link, 'profiles', this.profilesFor(link.home));
  }

  private add(name: unknown): Home | undefined {
    if (this.homes.length >= MAX_PROFILES) return undefined;
    // An ID is never used again, so nothing of a removed profile can come back in a new one.
    const home = this.open(newProfile(this.homes.map(({ profile }) => profile), cleanName(name), randomBytes(6).toString('hex')));
    this.homes.push(home);
    return home;
  }

  /** Makes a profile, from the TV itself. */
  addProfile(name: unknown): string | undefined {
    const home = this.add(name);
    if (home) this.profilesChanged();
    return home?.profile.id;
  }

  renameProfile(id: string, name: unknown): void {
    const home = this.homes.find(({ profile }) => profile.id === id);
    const clean = cleanName(name);
    if (!home || !clean) return;
    home.profile.name = clean;
    this.profilesChanged();
    this.sendState();
  }

  chooseProfile(id: string): void {
    const home = this.homes.find(({ profile }) => profile.id === id);
    if (home) this.switchTo(home);
  }

  /** Removes a profile with all it had on this TV, and unlinks its devices from it. The last one stays. */
  removeProfile(id: string): void {
    const home = this.homes.find(({ profile }) => profile.id === id);
    if (!home || this.homes.length < 2) return;
    if (home === this.home) this.switchTo(this.homes.find((other) => other !== home)!);
    this.homes = this.homes.filter((other) => other !== home);
    // Each of them chooses again, also when one profile is left. Otherwise its history would end up with someone else's.
    for (const device of this.config.devices) if ((device.profile ?? FIRST) === id) device.profile = '';
    const links = this.devices(home);
    home.erase();
    this.profilesChanged();
    links.forEach((link) => this.end(link));
  }

  /** The device connects again, for its new profile. */
  private end(link: Link): void {
    link.isOver = true;
    link.socket.close();
  }

  /**
   * Puts another profile on the screen. What played before is saved for the old one first. The app gets the new profile before anything else,
   * and its reports say which profile they are about, so a late one about the old video changes nothing.
   */
  private switchTo(home: Home): void {
    if (home === this.home) return;
    this.savePosition();
    this.tellFinished();
    this.asked += 1;
    this.finished = undefined;
    this.isTold = false;
    this.current = undefined;
    this.state = IDLE;
    this.viewing = new Viewing(false);
    this.home = home;
    this.config.active = home.profile.id;
    this.saveConfig();
    this.sendSnapshot();
    this.sendAppearance();
    this.sendState();
  }

  /** A device chooses its profile, or makes one. */
  private chooseFor(link: Link, body: any, id: string): void {
    const device = this.config.devices.find((known) => known.id === link.deviceId);
    const isNew = typeof body.name === 'string';
    const home = isNew ? this.add(body.name) : this.homes.find(({ profile }) => profile.id === body.id);
    if (!device || !home) return this.send(link, 'error', { code: 'profile' }, id);
    const old = this.homeOf(device);
    device.profile = home.profile.id;
    // The old profile's devices no longer recognise this one.
    if (old && old !== home) old.profile.group = newGroup();
    this.send(link, 'profile.done', { profile: home.card }, id);
    for (const other of Array.from(this.links)) if (other.deviceId === device.id) this.end(other);
    this.profilesChanged();
  }

  // The local library

  private sendLocal(link: Link, entries: LocalEntry[]): void {
    const own = entries.map((entry) => ({ ...entry, changed: entry.changed - link.offset }));
    for (let start = 0; start < own.length; start += MESSAGE_SIZE) this.send(link, 'local', { entries: own.slice(start, start + MESSAGE_SIZE) });
  }

  private receiveLocal(link: Link, home: Home, entries: unknown): void {
    if (!Array.isArray(entries)) return;
    const shifted = entries.slice(0, MESSAGE_SIZE).map((entry) => ({ ...entry, changed: Math.min(entry?.changed + link.offset, Date.now()) }));
    this.localChanged(home, home.local.merge(shifted), link);
  }

  /** Draws the library again, and tells the profile's devices what was new. */
  private localChanged(home: Home, entries: LocalEntry[], except?: Link): void {
    if (!entries.length) return;
    this.sendSnapshot(home);
    for (const link of this.devices(home, except)) this.sendLocal(link, entries);
  }

  /** Adds a title to the local library on this TV, or removes it. */
  keep(home: Home, title: Title, isIn: boolean): void {
    this.localChanged(home, home.local.set(title, isIn));
  }

  /** What the filters need, once it has been looked up. */
  learn(home: Home, id: string, details: Partial<Title>): void {
    this.localChanged(home, home.local.learn(id, details));
  }

  /** Chooses the library that this TV shows. */
  showLibrary(home: Home, source: LibrarySource): void {
    home.local.show(source);
    this.sendSnapshot(home);
  }

  /** Takes the look of a device, unless another device's look was changed later. */
  private setAppearance(home: Home, { accent, onAccent, picture, art, changed }: any): void {
    const isColour = (value: unknown) => typeof value === 'string' && /^#[0-9a-f]{6}$/i.test(value);
    if (!isColour(accent) || !isColour(onAccent) || !Number.isFinite(changed) || changed <= (home.appearance?.changed ?? 0)) return;
    // It ends up in the app's styles, so nothing but Base64 is taken.
    const isPicture = typeof picture === 'string' && /^[A-Za-z0-9+/]*={0,2}$/.test(picture);
    home.appearance = { accent, onAccent, picture: isPicture ? picture : '', art: art !== false, changed };
    void home.store.save('appearance', home.appearance);
    if (home === this.home) this.sendAppearance();
  }

  /** Shows or hides YouTube and Twitch, unless another device chose later. */
  private setOnline(home: Home, { youTube, twitch, twitchClient, changed }: any): void {
    if (typeof youTube !== 'boolean' || !Number.isFinite(changed)) return;
    const before = home.online;
    // The same choice again can add what an app from before 0.35 left out.
    const isMore = changed === before?.changed && before?.twitch === undefined && typeof twitch === 'boolean';
    if (changed <= (before?.changed ?? 0) && !isMore) return;
    // Each device has its own field for the Client ID, and one without it does not take it away.
    const client = typeof twitchClient === 'string' && /^\w{1,60}$/.test(twitchClient) ? twitchClient : before?.twitchClient;
    home.online = { youTube, changed, ...(typeof twitch === 'boolean' ? { twitch } : {}), ...(client ? { twitchClient: client } : {}) };
    void home.store.save('online', home.online);
    this.sendSnapshot(home);
  }

  private sendAppearance(): void {
    this.app?.({ event: 'look', look: this.home.appearance });
  }

  private handOff(link: Link, home: Home, body: Handoff, id: string): void {
    if (!this.app || !this.appOpen) return this.send(link, 'failed', { file: body.file, reason: 'appClosed' }, id);
    if (home !== this.home && this.isBusy && body.replaces !== true) return this.send(link, 'failed', { file: body.file, reason: 'busy' }, id);
    this.switchTo(home);
    const asked = ++this.asked;
    const channel = twitchChannel(body.file);
    if (channel) return void this.handOffChannel(home, body, channel, asked);
    this.rememberSource(home, body);
    this.start(body);
    this.app({ event: 'handoff', handoff: body, profile: home.profile.id });
  }

  /** A live channel comes without a link, because Twitch gives each device its own. */
  private async handOffChannel(home: Home, body: Handoff, channel: string, asked: number): Promise<void> {
    try {
      const stream = await this.twitch!.stream(channel);
      if (asked !== this.asked || !this.app) return;
      const handoff: Handoff = { ...body, ...stream, position: 0, duration: 0, playAt: undefined };
      this.start(handoff);
      this.app({ event: 'handoff', handoff, profile: home.profile.id });
    } catch (error) {
      if (asked !== this.asked) return;
      log(`Twitch: ${error instanceof TwitchError ? error.code : 'error'}`);
      this.broadcast(home, 'failed', { file: body.file, reason: error instanceof TwitchError ? error.reason : 'twitch' });
    }
  }

  /** Keeps where a video that is not in the library came from, so that its skip times and next episode can be found. */
  private rememberSource(home: Home, video: Handoff): void {
    if (!video.source) return;
    const sources = home.settings.sources ?? {};
    if (JSON.stringify(sources[video.file]) === JSON.stringify(video.source)) return;
    home.settings.sources = keepNewest({ ...sources, [video.file]: video.source }, video.file, home.positions);
    home.saveSettings();
  }

  // Positions

  private sendPositions(link: Link, records: PositionRecord[]): void {
    const own = records.map((record) => ({ ...record, changed: record.changed - link.offset }));
    this.send(link, 'positions', { records: own });
  }

  private receivePositions(link: Link, home: Home, records: unknown): void {
    if (!Array.isArray(records)) return;
    const accepted = records
      .slice(0, 500)
      .filter((record) => record && typeof record.file === 'string' && Number.isFinite(record.position) && Number.isFinite(record.changed))
      .map((record) => ({ ...record, changed: Math.min(record.changed + link.offset, Date.now()) }))
      .filter((record) => home.positions.put(record));
    if (!accepted.length) return;
    this.sendSnapshot(home);
    for (const other of this.devices(home, link)) this.sendPositions(other, accepted);
  }

  /** Leaves a show out of Continue Watching, on every device, until another episode of it is played. */
  hideNext(home: Home, show: number): void {
    if (!home.upNext.hide(show)) return;
    this.sendSnapshot(home);
    this.broadcast(home, 'upnext', home.upNext.list);
  }

  /** The next episodes for Continue Watching, with the addon that each show came from last. */
  private nextCards({ settings, positions, upNext }: Home): NextCard[] | undefined {
    const sources = Object.entries(settings.sources ?? {})
      .map(([file, source]) => ({ item: itemOf(source), provider: source.provider, record: positions.get(file) }))
      .sort((a, b) => (b.record?.changed ?? 0) - (a.record?.changed ?? 0));
    return upNext.shown
      // The library says so for its own videos. Trakt hears of an episode a moment after it was finished here.
      ?.filter(({ show, season, episode, time }) => !sources.some(({ item, record }) =>
        item?.kind === 'show' && item.number === show && item.season === season && item.episodes[0] === episode && !!record?.watched && record.changed > time))
      .map((next) => ({ ...next, provider: sources.find(({ item, provider }) => provider && item?.kind === 'show' && item.number === next.show)?.provider }));
  }

  mark(home: Home, files: { file: string; title: string; folder: string }[], watched: boolean): void {
    const start = Date.now() - files.length;
    const records = files.map(({ file, title, folder }, index) => {
      const old = home.positions.get(file);
      const changed = Math.max(start + index + 1, (old?.changed ?? 0) + 1);
      return { file, title, folder, position: 0, duration: old?.duration ?? 0, watched, marked: watched ? true : undefined, changed, device: this.config.tvName };
    });
    const accepted = records.filter((record) => home.positions.put(record));
    if (!accepted.length) return;
    // A mark by hand on the TV is a play in the TV's own Trakt account, at the time it was marked, also for a video
    // that came from an addon and is not in the library. The iPad or iPhone waits for the TV to tell it.
    // Nothing is sent when it was not accepted above, when it is unwatched, or when the TV is not signed in to Trakt.
    if (watched && home.trakt?.isSignedIn) {
      const marks: { item: Item; time: number; duration: number }[] = [];
      for (const record of accepted) {
        const item = home.library.item(record.file) ?? itemOf(home.settings.sources?.[record.file]) ?? linked(record.file);
        if (item) marks.push({ item, time: record.changed, duration: record.duration });
        if (home === this.home && this.current?.file === record.file) this.isTold = true;
      }
      home.trakt.marked(marks);
    }
    this.sendSnapshot(home);
    for (const link of this.devices(home)) this.sendPositions(link, accepted);
  }

  private savePosition(): void {
    const { state, current, home } = this;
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
    if (home.positions.put(record, extras)) for (const link of this.devices(home)) this.sendPositions(link, [record]);
  }

  /** Tells Trakt once about a video that was finished here. */
  private tellFinished(): void {
    const { finished } = this;
    if (!finished || this.isTold) return;
    this.isTold = true;
    const item = this.home.library.item(finished.file) ?? linked(finished.file);
    if (item) this.home.trakt?.finished(item, finished.changed, finished.duration);
  }

  /** What Trakt can show as playing for a profile: null when nothing plays, and undefined while that is not clear. */
  look(home: Home): Look | null | undefined {
    if (home !== this.home) return null;
    const { state, current } = this;
    if (state.status === 'loading' || state.status === 'buffering') return undefined;
    const duration = state.duration || current?.duration || 0;
    if (state.status !== 'playing' || !current || state.file !== current.file || !duration) return null;
    const item = home.library.item(current.file) ?? linked(current.file);
    return item && item.episodes.length < 2 ? { item, position: state.position, duration, watched: this.viewing.watched } : null;
  }

  /** Tells the profile's devices whether it is signed in to Trakt on this TV. */
  traktChanged(home: Home): void {
    this.broadcast(home, 'trakt', { signedIn: home.trakt?.isSignedIn ?? false });
  }

  /**
   * Asks every iPad or iPhone of the profile to refresh its library and Trakt history, and sends the TV app a fresh snapshot
   * so that it redraws at once, even before any device answers. Returns how many devices were asked.
   */
  askRefresh(): number {
    const links = this.devices(this.home);
    if (links.length) this.broadcast(this.home, 'refresh', {});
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
    const { deviceId: known, deviceName: name } = pairing;
    const old = this.config.devices.find((device) => device.id === known);
    // With one profile there is nothing to choose. Otherwise the device chooses next, even when it had a profile before.
    const [only, second] = this.homes;
    const device: Device = { id: known, name, secretHash: sha256(secret), profile: second ? '' : only.profile.id };
    const devices = [...this.config.devices.filter((other) => other.id !== known), device];
    this.config.devices = devices.slice(-MAX_DEVICES);
    for (const gone of [...(old && second ? [old] : []), ...devices.slice(0, -MAX_DEVICES)]) this.regroup(gone);
    for (const other of Array.from(this.links)) if (other.deviceId === known && other !== link) this.end(other);
    link.deviceId = known;
    link.home = this.homeOf(device);
    this.endPairing();
    this.send(link, 'pair.done', { tvId: this.config.tvId, tvName: this.config.tvName, secret, ...this.profilesFor(link.home) }, id);
    this.profilesChanged();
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

  /** A device has left its profile, so the others get a new key to recognise each other with. */
  private regroup(device: Device): void {
    const home = this.homeOf(device);
    if (home) home.profile.group = newGroup();
  }

  /** Unlinks a device of the profile on the screen, from the TV itself. */
  unlink(deviceId: string): void {
    const device = this.config.devices.find((known) => known.id === deviceId);
    if (device && this.homeOf(device) === this.home) this.forget(deviceId, this.home);
  }

  private forget(deviceId?: string, home?: Home): void {
    const device = this.config.devices.find((known) => known.id === deviceId);
    this.config.devices = this.config.devices.filter((other) => other !== device);
    if (device) this.regroup(device);
    if (home && !this.config.devices.some((other) => this.homeOf(other) === home)) home.signOut();
    for (const other of Array.from(this.links)) if (other.deviceId === deviceId) this.end(other);
    this.profilesChanged();
  }

  // Stremio addons

  private sendAddons(link: Link, entries: AddonEntry[]): void {
    if (entries.length) this.send(link, 'addons', { entries: entries.map((entry) => ({ ...entry, changed: entry.changed - link.offset })) });
  }

  private receiveAddons(link: Link, home: Home, entries: unknown): void {
    if (!Array.isArray(entries)) return;
    const shifted = entries.slice(0, 500).map((entry) => ({ ...entry, changed: Math.min(entry?.changed + link.offset, Date.now()) }));
    this.addonsChanged(home, home.addons.merge(shifted), link);
  }

  /** Keeps what was new, and tells the profile's devices, so that they all have the same addons. */
  private addonsChanged(home: Home, entries: AddonEntry[], except?: Link): void {
    if (!entries.length) return;
    home.saveSettings();
    this.sendSnapshot(home);
    for (const link of this.devices(home, except)) this.sendAddons(link, entries);
  }

  /** Adds an addon on this TV, gives it another name, or removes it without a name. */
  setAddon(home: Home, address: string, name?: string): void {
    this.addonsChanged(home, home.addons.set(address, name));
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
    // The profile comes first, because the look belongs to it.
    this.sendSnapshot();
    this.sendAppearance();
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
    this.sendState();
  }

  /** Remembers what the TV app is playing when it starts a video by itself. */
  playing(home: Home, handoff: Handoff): void {
    // Another profile took over while the link was being made.
    if (home !== this.home) throw Object.assign(new Error('profile'), { code: 'PROFILE' });
    this.rememberSource(home, handoff);
    this.start(handoff);
  }

  private start(video: Handoff): void {
    this.savePosition();
    this.tellFinished();
    this.finished = undefined;
    this.isTold = false;
    this.current = video;
    const channel = twitchChannel(video.file);
    if (channel) this.home.watched(channel);
    this.viewing = new Viewing(this.home.positions.get(video.file)?.watched ?? false);
  }

  report(report: AppReport): void {
    this.visible = report.visible;
    // It can still be about the video that another profile was watching. Its place was saved when the profile changed.
    if (report.profile !== undefined && report.profile !== this.home.profile.id) return;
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
    this.sendState();
    if (report.started) this.broadcast(this.home, 'started', report.started);
    if (report.failed) this.broadcast(this.home, 'failed', report.failed);
  }

  /** Twitch's settings of a profile changed on this TV. */
  twitchChanged(home: Home): void {
    this.sendSnapshot(home);
  }

  /** What the screen shows. A change to a profile that is not on the screen shows once it is. */
  private sendSnapshot(home = this.home): void {
    if (home !== this.home) return;
    const upNext = this.nextCards(home);
    this.app?.({
      event: 'snapshot',
      tvName: this.config.tvName,
      cards: home.positions.continueWatching(!!upNext),
      hasKey: home.settings.torboxKey !== '',
      library: home.library.version,
      local: home.local.version,
      stremio: home.settings.stremio ?? [],
      upNext,
      youTube: home.online?.youTube ?? false,
      twitch: { ...home.twitch.card, isOn: home.online?.twitch ?? false, canSignIn: !!home.online?.twitchClient, channels: home.channels },
      profile: home.profile.id,
      profiles: this.homes.map((one) => ({ ...one.card, devices: this.config.devices.filter((device) => this.homeOf(device) === one).map(({ id, name }) => ({ id, name })) })),
    });
  }
}
