import { randomBytes } from 'crypto';
import type { Appearance, Online, Profile } from '../../../shared/protocol';
import { Library } from './library';
import { LocalLibrary } from './local';
import { Positions } from './positions';
import { type Config, FIRST, ProfileStore, type Settings, type Store, type StoredProfile } from './store';
import type { Trakt } from './trakt';
import { UpNext } from './upnext';

export const MAX_PROFILES = 8;
const NAME_LENGTH = 24;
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

/** Everything on this TV that belongs to one profile. */
export class Home {
  readonly positions: Positions;
  readonly library: Library;
  readonly upNext: UpNext;
  readonly local: LocalLibrary;
  readonly settings: Settings;
  trakt?: Trakt;
  /** The accent and wallpaper that a device sent last. */
  appearance?: Appearance;
  /** The online services that a device switched on or off last. */
  online?: Online;
  isRemoved = false;

  constructor(readonly profile: StoredProfile, readonly store: ProfileStore, config: Config, private saveConfig: () => void) {
    const { saved } = store;
    this.positions = new Positions(store, saved);
    this.library = new Library(store, saved);
    this.upNext = new UpNext(store, saved);
    this.local = new LocalLibrary(store, saved);
    this.appearance = saved.get('appearance');
    this.online = saved.get('online');
    this.settings = this.isFirst ? config : saved.get('settings') ?? { torboxKey: '', stremio: [] };
    // Settings from before addons existed have none yet.
    this.settings.stremio ??= [];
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

  /** Without a device, a profile keeps no sign-ins. */
  signOut(): void {
    Object.assign(this.settings, { torboxKey: '', stremio: [] });
    // An addon's address and its links can hold a key.
    delete this.settings.streamFilter;
    for (const [file, source] of Object.entries(this.settings.sources ?? {})) if (source.link) delete this.settings.sources![file];
    this.library.clear();
    this.local.clear();
    this.upNext.clear();
    this.trakt?.signOut();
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
