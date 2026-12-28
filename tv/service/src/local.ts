import type { LibrarySource } from '../../../shared/internal';
import { localId } from '../../../shared/local';
import type { LocalEntry, Title } from '../../../shared/protocol';
import type { Store } from './store';

/** One message can hold 1 MB. */
export const MESSAGE_SIZE = 400;
/** Clocks are matched when devices connect, but never to the millisecond. The same action seen twice is closer together than this. */
const SAME_TIME = 5000;
const KEEP_REMOVED = 365 * 24 * 60 * 60 * 1000;
const MOST = 5000;
const PAGE = 60;
/** Titles are spread over a few rows of the database, so that a change writes only a small part of a long list. */
const ROWS = 16;

const text = (value: unknown, most: number) => (typeof value === 'string' && value ? value.slice(0, most) : undefined);
const texts = (value: unknown, most: number) => (Array.isArray(value) ? value.filter((one) => typeof one === 'string').slice(0, most).map((one) => one.slice(0, 80)) : undefined);
/** The path of a picture ends up in an address, so it cannot be anything else. */
const path = (value: unknown) => (typeof value === 'string' && /^\/[\w.-]{1,100}$/.test(value) ? value : undefined);
const without = <Value extends object>(value: Value): Value => JSON.parse(JSON.stringify(value));

/** Leaves out what does not belong in an entry. */
function clean(given: any, changed: unknown): LocalEntry | undefined {
  const id = localId(given?.id);
  if (!id || id !== given.id || typeof changed !== 'number' || !Number.isFinite(changed)) return undefined;
  if (given.removed === true) return { id, changed, removed: true };
  const name = text(given.name, 300);
  if (!name) return undefined;
  return without({
    id,
    changed,
    name,
    originalName: text(given.originalName, 300),
    year: Number.isInteger(given.year) ? given.year : undefined,
    genres: texts(given.genres, 20),
    rating: Number.isFinite(given.rating) ? given.rating : undefined,
    poster: path(given.poster),
    backdrop: path(given.backdrop),
    language: text(given.language, 10),
    themes: texts(given.themes, 100),
  });
}

/**
 * The titles that were added by hand, whether or not they are in TorBox. This TV and the devices linked to it have the same list: for each
 * title, whatever was done last counts. The apps have the same rules in LocalLibrary.swift.
 *
 * Nothing here sends anything. `merge`, `set` and `learn` return what was new, for the hub to pass on.
 */
export class LocalLibrary {
  /** Changes when anything here changes. */
  version = Date.now();
  source: LibrarySource = 'local';
  private entries = new Map<string, LocalEntry>();
  private readonly prefix: string;

  /** On a TV, each profile can have a library of its own. Until there are profiles, everything belongs to the first. */
  constructor(private store: Store, saved: Map<string, any>, profile = '1') {
    this.prefix = `local:${profile}:`;
    if (saved.get(`${this.prefix}info`)?.source === 'torbox') this.source = 'torbox';
    for (let row = 0; row < ROWS; row += 1) {
      for (const entry of (saved.get(this.prefix + row)?.entries ?? []) as LocalEntry[]) {
        if (!entry.removed || Date.now() - entry.changed < KEEP_REMOVED) this.entries.set(entry.id, entry);
      }
    }
  }

  /** Also the titles that were removed, for the devices. */
  get all(): LocalEntry[] {
    return Array.from(this.entries.values());
  }

  page(from: number): { version: number; source: LibrarySource; total: number; entries: LocalEntry[] } {
    const shown = this.all.filter(({ removed }) => !removed);
    return { version: this.version, source: this.source, total: shown.length, entries: shown.slice(from, from + PAGE) };
  }

  /** Takes in what a device knows, with its times on the clock of this TV. */
  merge(given: unknown[]): LocalEntry[] {
    return this.save(given.map((entry: any) => clean(entry, entry?.changed)).filter((entry): entry is LocalEntry => !!entry && this.put(entry)));
  }

  set(title: Title, isIn: boolean): LocalEntry[] {
    const old = this.entries.get(title.id);
    if (!!old && !old.removed === isIn) return [];
    if (!old && !isIn) return [];
    // A clock that was put back must not keep the newest action out.
    const entry = clean(isIn ? title : { id: title.id, removed: true }, Math.max(Date.now(), (old?.changed ?? 0) + 1));
    if (!entry || (!old && this.entries.size >= MOST)) return [];
    this.entries.set(entry.id, entry);
    return this.save([entry]);
  }

  /** Fills in what the filters need, when the title is still in the list. */
  learn(id: string, { themes, language }: Partial<Title>): LocalEntry[] {
    const old = this.entries.get(id);
    if (!old || old.removed || old.themes || !themes) return [];
    return this.merge([{ ...old, themes, language: language ?? old.language }]);
  }

  show(source: LibrarySource): void {
    this.source = source;
    this.version += 1;
    void this.store.save(`${this.prefix}info`, { source });
  }

  clear(): void {
    const all = this.all;
    this.entries.clear();
    this.save(all);
    this.show('local');
  }

  /** Returns whether the entry was new. */
  private put(entry: LocalEntry): boolean {
    const old = this.entries.get(entry.id);
    if (!old) {
      if (this.entries.size >= MOST) return false;
    } else if (!old.removed === !entry.removed) {
      // The themes are looked up a moment after a title was added.
      if (!old.removed && !old.themes && entry.themes) {
        Object.assign(entry, { ...old, themes: entry.themes, language: entry.language ?? old.language });
      } else if (entry.changed <= old.changed + SAME_TIME) return false;
    } else if (entry.changed <= old.changed) return false;
    if (old?.themes && !entry.removed && !entry.themes) Object.assign(entry, { themes: old.themes, language: entry.language ?? old.language });
    this.entries.set(entry.id, entry);
    return true;
  }

  /** Writes the rows that these entries are in. */
  private save(changed: LocalEntry[]): LocalEntry[] {
    if (!changed.length) return changed;
    this.version += 1;
    const row = ({ id }: LocalEntry) => Number(id.split(':')[1]) % ROWS;
    const { all } = this;
    for (const number of Array.from(new Set(changed.map(row)))) {
      void this.store.save(this.prefix + number, { entries: all.filter((entry) => row(entry) === number) });
    }
    return changed;
  }
}

export { localId };
