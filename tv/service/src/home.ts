import { randomBytes } from 'crypto';
import type { Appearance, Online, Profile, StreamSource } from '../../../shared/protocol';
import { linkedItem, startOf } from '../../../shared/streams';
import { Addons } from './addons';
import { itemOf, Library } from './library';
import { LocalLibrary } from './local';
import { Positions } from './positions';
import { type Config, FIRST, ProfileStore, type Settings, type Store, type StoredProfile } from './store';
import type { Item, Trakt } from './trakt';
import type { TwitchAccount } from './twitchaccount';
import { UpNext } from './upnext';

export const MAX_PROFILES = 8;
const NAME_LENGTH = 24;
const MOST_CHANNELS = 12;
/** White letters are readable on each of them. */
const COLOURS = ['#3D7BD9', '#C2476B', '#2E8B6B', '#A8641C', '#7A5BC7', '#B5483A', '#33808F', '#6B7280'];

export const newGroup = () => randomBytes(32).toString('hex');

export const cleanName = (name: unknown) => String(name ?? '').replace(/\s+/g, ' ').trim().slice(0, NAME_LENGTH);

/** The first name that is free, such as "Profile 2", and a colour that is not used yet. */
export function newProfile(others: StoredProfile[], name: string, id: string): StoredProfile {
  let number = others.length + 1;
  while (others.some((other) => other.name === `Profile ${number}`)) number += 1;
  const colour = COLOURS.find((one) => !others.some((other) => other.colour === one)) ?? COLOURS[others.length % COLOURS.length];
  return { id, name: name || `Profile ${number}`, colour, group: newGroup() };
}

/** The movie or episode that the ID of an addon's own link says. */
function linkOf(file: string): Item | undefined {
  const item = linkedItem(file);
  if (!item) return undefined;
  const { kind, number, season, episode } = item;
  return { kind, number, season, episodes: kind === 'show' ? [episode!] : [] };
}

/** Everything on this TV that belongs to one profile. */
export class Home {
  readonly positions: Positions;
  readonly library: Library;
  readonly upNext: UpNext;
  readonly local: LocalLibrary;
  readonly addons: Addons;
  readonly settings: Settings;
  trakt?: Trakt;
  /** The accent and wallpaper that a device sent last. */
  appearance?: Appearance;
  /** The online services that a device switched on or off last. */
  online?: Online;
  /** The channels that played here last, newest first. */
  channels: string[];
  twitch!: TwitchAccount;
  isRemoved = false;

  constructor(readonly profile: StoredProfile, readonly store: ProfileStore, config: Config, private saveConfig: () => void) {
    const { saved } = store;
    this.positions = new Positions(store, saved);
    this.library = new Library(store, saved);
    this.upNext = new UpNext(store, saved);
    this.local = new LocalLibrary(store, saved);
    this.appearance = saved.get('appearance');
    this.online = saved.get('online');
    this.channels = saved.get('channels') ?? [];
    this.settings = this.isFirst ? config : saved.get('settings') ?? { torboxKey: '', stremio: [] };
    // Settings from before addons existed have none yet.
    this.settings.stremio ??= [];
    this.addons = new Addons(this.settings);
  }

  get isFirst(): boolean {
    return this.profile.id === FIRST;
  }

  /** What a device or the TV app may know about the profile. */
  get card(): Profile {
    const { id, name, colour } = this.profile;
    return { id, name, colour };
  }

  saveSettings(): void {
    if (this.isRemoved) return;
    if (this.isFirst) this.saveConfig();
    else void this.store.save('settings', this.settings);
  }

  /** Where a video carries on. The place belongs to the movie or episode, so it is kept when it plays from another file or addon. */
  start(file: string, source?: StreamSource): number {
    const { positions, library, settings } = this;
    const itemIn = (other: string) => library.item(other) ?? itemOf(settings.sources?.[other]) ?? linkOf(other);
    const item = library.item(file) ?? itemOf(source) ?? itemIn(file);
    const same = (other?: Item) => !!item && !!other && other.kind === item.kind && other.number === item.number &&
      other.season === item.season && other.episodes[0] === item.episodes[0];
    const newest = Object.entries(positions.all())
      .filter(([other]) => other === file || same(itemIn(other)))
      .sort(([, a], [, b]) => b.changed - a.changed)[0];
    return startOf(file, newest?.[1], newest?.[0]);
  }

  /** Remembers a live channel for the page of Twitch. */
  watched(channel: string): void {
    if (this.isRemoved || this.channels[0] === channel) return;
    this.channels = [channel, ...this.channels.filter((other) => other !== channel)].slice(0, MOST_CHANNELS);
    void this.store.save('channels', this.channels);
  }

  /** Without a device, a profile keeps no sign-ins. */
  signOut(): void {
    this.settings.torboxKey = '';
    this.addons.clear();
    // An addon's address and its links can hold a key.
    delete this.settings.streamFilter;
    for (const [file, source] of Object.entries(this.settings.sources ?? {})) if (source.link) delete this.settings.sources![file];
    this.library.clear();
    this.local.clear();
    this.upNext.clear();
    if (this.channels.length) void this.store.save('channels', (this.channels = []));
    this.trakt?.signOut();
    this.twitch.signOut();
    this.saveSettings();
  }

  /** Removes everything that this profile had on the TV. */
  erase(): void {
    this.signOut();
    delete this.settings.sources;
    this.saveSettings();
    this.isRemoved = true;
    this.trakt?.close();
    this.store.erase();
  }
}

export function openHome(profile: StoredProfile, store: Store, all: Map<string, any>, config: Config, saveConfig: () => void): Home {
  return new Home(profile, new ProfileStore(store, all, profile.id), config, saveConfig);
}
