import type { Card, Watched } from '../../../shared/internal';
import type { FileRef, Title, TitleFile } from '../../../shared/protocol';

export interface Place {
  season: number;
  episode: number;
}

/** The library on the TV: the titles, and how far each file has been watched. The iPad app has the same rules in Catalogue.swift. */
export class Titles {
  list: Title[] = [];
  watched: Record<string, Watched> = {};
  private byFile = new Map<string, { title: Title; file: TitleFile }>();

  set(list: Title[]): void {
    this.list = list;
    this.byFile.clear();
    for (const title of list) for (const file of title.files) this.byFile.set(file.file, { title, file });
  }

  get(id: string): Title | undefined {
    return this.list.find((title) => title.id === id);
  }

  of(file: string): { title: Title; file: TitleFile } | undefined {
    return this.byFile.get(file);
  }

  seasons(title: Title): number[] {
    const all = new Set(title.files.filter((file) => file.season !== undefined).map((file) => file.season!));
    // Specials come last.
    return Array.from(all).sort((a, b) => (a || Infinity) - (b || Infinity));
  }

  episodes(title: Title, season: number): number[] {
    const all = new Set<number>();
    for (const file of title.files) if (file.season === season) file.episodes?.forEach((episode) => all.add(episode));
    return Array.from(all).sort((a, b) => a - b);
  }

  /** Every file for an episode, or for the movie, with the largest first. */
  versions(title: Title, place?: Place): TitleFile[] {
    if (!place) return title.files;
    return title.files.filter((file) => file.season === place.season && file.episodes?.includes(place.episode));
  }

  /** The newest record among all versions, so that another version carries on from the same place. */
  record(title: Title, place?: Place): Watched | undefined {
    return this.versions(title, place)
      .map(({ file }) => this.watched[file])
      .filter(Boolean)
      .sort((a, b) => b.changed - a.changed)[0];
  }

  /** The version watched last, or the largest. */
  version(title: Title, place?: Place): TitleFile {
    const all = this.versions(title, place);
    const seen = all.filter(({ file }) => this.watched[file]);
    return seen.sort((a, b) => this.watched[b.file].changed - this.watched[a.file].changed)[0] ?? all[0];
  }

  /** Where a show carries on: the episode watched last, or the one after it when that one has been watched. */
  current(title: Title): Place | undefined {
    const places: Place[] = [];
    for (const season of this.seasons(title)) for (const episode of this.episodes(title, season)) places.push({ season, episode });
    const latest = title.files
      .filter(({ file, episodes }) => this.watched[file] && episodes?.length)
      .sort((a, b) => this.watched[b.file].changed - this.watched[a.file].changed)[0];
    if (!latest) return places[0];
    const last = latest.episodes![latest.episodes!.length - 1];
    const at = places.findIndex(({ season, episode }) => season === latest.season && episode === last);
    return places[this.watched[latest.file].watched && at + 1 < places.length ? at + 1 : at];
  }

  /** The videos after this one in its folder, in name order. */
  following(file: string): FileRef[] {
    const known = this.of(file);
    if (!known) return [];
    const all: TitleFile[] = [];
    this.byFile.forEach((other) => {
      if (other.file.folder === known.file.folder) all.push(other.file);
    });
    all.sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
    const at = all.indexOf(known.file) + 1;
    return all.slice(at, at + 50).map((next) => ({ file: next.file, title: next.title }));
  }

  /** Each movie or show once. A file that was started is left out once another version of it was watched later. */
  continuing(cards: Card[]): Card[] {
    const seen = new Set<string>();
    return cards.filter((card) => {
      const known = this.of(card.file);
      if (!known || known.title.kind === 'folder') return true;
      const { title, file } = known;
      const place = file.season === undefined ? undefined : { season: file.season, episode: file.episodes![0] };
      if (this.record(title, place) !== this.watched[card.file] || seen.has(title.id)) return false;
      seen.add(title.id);
      return true;
    });
  }
}
