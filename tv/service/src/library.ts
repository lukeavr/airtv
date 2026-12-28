import type { LibraryPart, StreamSource, Title } from '../../../shared/protocol';
import type { Store } from './store';
import type { Item } from './trakt';

const prefix = 'library:';
/** Titles saved together. */
const GROUP = 40;
const PAGE = 60;

interface Saved {
  version: string;
  movieKey: string;
  groups: number;
}

/** The movie or episode that a Stremio source names, when it has The Movie Database's ID. */
export function itemOf(source: StreamSource | undefined): Item | undefined {
  if (!source) return undefined;
  const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(source.id ?? '')) ?? [];
  if (!number) return undefined;
  if (kind === 'movie') return { kind: 'movie', number: Number(number), episodes: [] };
  if (!Number.isInteger(source.season) || !Number.isInteger(source.episode)) return undefined;
  return { kind: 'show', number: Number(number), season: source.season, episodes: [source.episode!] };
}

/** The movies and shows, as the iPad or iPhone sent them. They stay on the TV, so that it works by itself. */
export class Library {
  version = '';
  movieKey = '';
  private titles: Title[] = [];
  private groups = 0;
  /** The parts received so far, for each connection. */
  private parts = new WeakMap<object, { version: string; titles: Title[]; next: number }>();

  constructor(private store: Store, saved: Map<string, any>) {
    const info: Saved | undefined = saved.get(`${prefix}info`);
    if (!info) return;
    const groups: Title[][] = Array.from({ length: info.groups }, (_, index) => saved.get(prefix + index)?.titles ?? []);
    // A write that was cut short leaves groups from two versions. The iPad then sends everything again.
    const whole = groups.every((_, index) => saved.get(prefix + index)?.version === info.version);
    this.groups = info.groups;
    this.movieKey = info.movieKey;
    this.titles = groups.reduce((all, group) => all.concat(group), []);
    this.version = whole ? info.version : '';
  }

  /** Returns whether this was the last part, so that the library is complete. */
  receive(from: object, { version, part, parts, movieKey, titles }: LibraryPart): boolean {
    if (typeof version !== 'string' || !Array.isArray(titles)) return false;
    const begun = part === 0 ? { version, titles: [], next: 0 } : this.parts.get(from);
    if (!begun || begun.version !== version || begun.next !== part) return false;
    begun.titles = begun.titles.concat(titles.filter((title) => title && typeof title.id === 'string' && Array.isArray(title.files)));
    begun.next += 1;
    this.parts.set(from, begun);
    if (begun.next < parts) return false;
    this.parts.delete(from);
    Object.assign(this, { version, movieKey: String(movieKey ?? ''), titles: begun.titles });
    this.save();
    return true;
  }

  page(from: number): { version: string; total: number; hasMovieKey: boolean; titles: Title[] } {
    return { version: this.version, total: this.titles.length, hasMovieKey: !!this.movieKey, titles: this.titles.slice(from, from + PAGE) };
  }

  /** The movie or episodes in a file, when The Movie Database has them. */
  item(file: string): Item | undefined {
    for (const { id, kind, files } of this.titles) {
      const found = files.find((other) => other.file === file);
      if (!found) continue;
      // A year after the number means a card that is not quite the title that was found.
      const number = Number(/^(?:movie|show):(\d+)(?:@\d+)?$/.exec(id)?.[1]);
      if (!number || kind === 'folder') return undefined;
      if (kind === 'movie') return { kind, number, episodes: [] };
      return found.season === undefined || !found.episodes?.length ? undefined : { kind, number, season: found.season, episodes: found.episodes };
    }
    return undefined;
  }

  /** The title that a file belongs to, when it is in the library. */
  title(file: string): Title | undefined {
    return this.titles.find((title) => title.files.some((other) => other.file === file));
  }

  clear(): void {
    Object.assign(this, { version: '', movieKey: '', titles: [] });
    this.save();
  }

  private save(): void {
    const { version, movieKey, titles, store } = this;
    const groups = Math.ceil(titles.length / GROUP);
    for (let index = 0; index < groups; index += 1) {
      void store.save(prefix + index, { version, titles: titles.slice(index * GROUP, (index + 1) * GROUP) });
    }
    for (let index = groups; index < this.groups; index += 1) void store.remove(prefix + index);
    this.groups = groups;
    void store.save(`${prefix}info`, { version, movieKey, groups });
  }
}
