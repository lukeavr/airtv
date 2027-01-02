import type { Card, NextCard, SeasonList, Watched } from '../../../shared/internal';
import { linkedItem, linkFile } from '../../../shared/streams';
import type { FileRef, Release, Title, TitleFile } from '../../../shared/protocol';

export interface Place {
  season: number;
  episode: number;
}

/** One card of Continue Watching: a video that was started, or the next episode of a show, with its file when the library has it. */
export type ShelfItem = { card: Card } | { next: NextCard; known?: { title: Title; file: TitleFile } };

const SHELF = 20;

/** What a mark as watched is meant for: an episode, everything up to it, a season or everything. */
export type Range = { place: Place } | { upTo: Place } | { season: number } | 'all';

/** The library on the TV: the titles, and how far each file has been watched. The iPad app has the same rules in Catalogue.swift. */
export class Titles {
  list: Title[] = [];
  /** Every episode of the shows that The Movie Database was asked about, for marks of what is not in TorBox. */
  lists = new Map<string, SeasonList[]>();
  /** The Movie Database can be asked. Without that, what is in TorBox is all there is. */
  canAsk = false;
  /** Told about a show whose list is needed, and is not known yet. */
  needsList: (title: Title) => void = () => {};
  private records: Record<string, Watched> = {};
  /** The places of each title that were watched or started, and have a record without a file in TorBox. */
  private linked?: Map<string, Place[]>;
  private byFile = new Map<string, { title: Title; file: TitleFile }>();

  get watched(): Record<string, Watched> {
    return this.records;
  }

  set watched(records: Record<string, Watched>) {
    this.records = records;
    this.linked = undefined;
  }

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

  /** The ID that the movie or episode has when it plays through an addon's own link. */
  private linkOf(title: Title, place?: Place): string | undefined {
    // Seasons of other years on a card of their own are not the show that was found.
    const [, kind, number] = /^(movie|show):(\d+)$/.exec(title.id) ?? [];
    if (!number || (kind === 'show') !== !!place) return undefined;
    return linkFile({ kind: kind as 'movie' | 'show', number: Number(number), ...place });
  }

  /** The title in The Movie Database, unless the card has seasons of other years. */
  private own(title: Title): boolean {
    return title.kind !== 'folder' && /^(movie|show):\d+$/.test(title.id);
  }

  /** It has files, or The Movie Database knows it. */
  canMark(title: Title): boolean {
    return title.files.length > 0 || this.own(title);
  }

  private linkedPlaces(title: Title): Place[] {
    if (!this.linked) {
      this.linked = new Map();
      for (const file of Object.keys(this.records)) {
        const item = linkedItem(file);
        const record = this.records[file];
        if (!item || !(record.watched || record.position > 0)) continue;
        const id = `${item.kind}:${item.number}`;
        const place = { season: item.season ?? 0, episode: item.episode ?? 0 };
        const all = this.linked.get(id);
        if (all) all.push(place);
        else this.linked.set(id, [place]);
      }
    }
    return this.linked.get(title.id) ?? [];
  }

  /** The episodes that have been shown, without the specials. One without a date can only be marked by itself. */
  private aired(list: SeasonList[]): Place[] {
    const now = new Date();
    const two = (value: number) => String(value).padStart(2, '0');
    const today = `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())}`;
    const all: Place[] = [];
    for (const { season, episodes } of list) for (const { number, aired } of episodes) if (aired && aired <= today) all.push({ season, episode: number });
    return all;
  }

  /** Whether everything that the range needs is known. */
  isWhole(title: Title, range: Range): boolean {
    return !this.canAsk || title.kind !== 'show' || !this.own(title) || (range !== 'all' && 'place' in range) || this.lists.has(title.id);
  }

  /**
   * The title with a file for each episode that has been shown and is not in TorBox, for marking. Its ID is the one that an addon's link to it
   * has, so the mark reaches the other devices and Trakt in the same way. The iPad app has the same rules in Marking.swift.
   */
  forMarks(title: Title, range: Range): Title {
    if (!this.own(title)) return title;
    const file = (place?: Place): TitleFile => {
      const name = title.name + (place ? `, S${place.season} E${place.episode}` : '');
      return { file: this.linkOf(title, place)!, title: name, name, detail: '', folder: '', season: place?.season, episodes: place && [place.episode] };
    };
    if (title.kind === 'movie') return title.files.length ? title : { ...title, files: [file()] };
    const key = ({ season, episode }: Place) => `${season}:${episode}`;
    const known = new Set(this.places(title).map(key));
    const missing = [...this.aired(this.lists.get(title.id) ?? []), ...this.linkedPlaces(title), ...(range !== 'all' && 'place' in range ? [range.place] : [])]
      .filter((place) => !known.has(key(place)) && known.add(key(place)));
    return { ...title, files: title.files.concat(missing.map(file)) };
  }

  /** The source that was watched last, also an addon's own link, so that another source carries on from the same place. */
  latest(title: Title, place?: Place): string | undefined {
    const files: (string | undefined)[] = this.versions(title, place).map(({ file }) => file);
    return files
      .concat(this.linkOf(title, place))
      .filter((file) => file && this.watched[file])
      .sort((a, b) => this.watched[b!].changed - this.watched[a!].changed)[0];
  }

  record(title: Title, place?: Place): Watched | undefined {
    return this.watched[this.latest(title, place) ?? ''];
  }

  /** What counts for a file that a mark is meant for: its own record, or a newer one from an addon's link. */
  private recordOf(title: Title, file: TitleFile, episode?: number): Watched | undefined {
    const own = this.watched[file.file];
    const place = file.season === undefined || !file.episodes?.length ? undefined : { season: file.season, episode: episode ?? file.episodes[0] };
    const link = this.watched[this.linkOf(title, place) ?? ''];
    return own && (!link || own.changed >= link.changed) ? own : link;
  }

  /** The version watched last, or the largest. */
  version(title: Title, place?: Place): TitleFile {
    const all = this.versions(title, place);
    const seen = all.filter(({ file }) => this.watched[file]);
    return seen.sort((a, b) => this.watched[b.file].changed - this.watched[a.file].changed)[0] ?? all[0];
  }

  /** Where a show carries on: the episode watched last, or the one after it when that one has been watched. */
  current(title: Title): Place | undefined {
    const places = this.places(title);
    const latest = title.files
      .filter(({ episodes }) => episodes?.length)
      .map((file) => ({ file, last: file.episodes![file.episodes!.length - 1] }))
      .map(({ file, last }) => ({ file, last, record: this.recordOf(title, file, last) }))
      .filter(({ record }) => record)
      .sort((a, b) => b.record!.changed - a.record!.changed)[0];
    if (!latest) return places[0];
    const at = places.findIndex(({ season, episode }) => season === latest.file.season && episode === latest.last);
    return places[latest.record!.watched && at + 1 < places.length ? at + 1 : at];
  }

  /** Every episode in order. */
  private places(title: Title): Place[] {
    const places: Place[] = [];
    for (const season of this.seasons(title)) for (const episode of this.episodes(title, season)) places.push({ season, episode });
    return places;
  }

  /** The newest file of each episode in the range, in order. For anything but a show, every video, or one file of a movie. */
  private range(title: Title, range: Range): TitleFile[] {
    if (title.kind === 'folder') return title.files;
    if (title.kind === 'movie') return [this.version(title)];
    const wanted = this.places(title).filter((place) => {
      // Specials that are not in TorBox are marked by themselves, or with their season.
      if (range === 'all') return !!place.season || this.versions(title, place).some(({ file }) => !file.startsWith('link:'));
      if ('season' in range) return place.season === range.season;
      if ('place' in range) return place.season === range.place.season && place.episode === range.place.episode;
      // Specials are listed last, but do not come after the other seasons.
      const { season, episode } = range.upTo;
      return !place.season === !season && (place.season < season || (place.season === season && place.episode <= episode));
    });
    return Array.from(new Set(wanted.map((place) => this.version(title, place))));
  }

  isWatched(title: Title, range: Range): boolean {
    const files = this.range(title, range);
    return files.length > 0 && files.every((file) => this.recordOf(title, file)?.watched);
  }

  /** Everything has been watched. This is asked for every poster on the screen, so it goes through the files only once. */
  isDone(title: Title): boolean {
    const { watched } = this;
    if (!title.files.length) return this.isOutsideDone(title);
    if (!title.files.some((file) => watched[file.file]?.watched || this.recordOf(title, file)?.watched)) return false;
    if (title.kind === 'folder') return title.files.every(({ file }) => watched[file]?.watched);
    if (title.kind === 'movie') return !!this.record(title)?.watched;
    const newest = new Map<string, Watched | undefined>();
    for (const file of title.files) {
      for (const episode of file.episodes ?? []) {
        const place = `${file.season}:${episode}`;
        const [old, record] = [newest.get(place), this.recordOf(title, file, episode)];
        newest.set(place, old && (!record || old.changed >= record.changed) ? old : record);
      }
    }
    return Array.from(newest.values()).every((record) => record?.watched);
  }

  /** The same for a title that is not in TorBox: every episode of a show that has been shown, without the specials. */
  private isOutsideDone(title: Title): boolean {
    if (title.kind !== 'show') return !!this.record(title)?.watched;
    // Most shows have no record at all, and need no list.
    if (!this.linkedPlaces(title).some((place) => place.season > 0 && this.record(title, place)?.watched)) return false;
    const list = this.lists.get(title.id);
    if (!list) {
      this.needsList(title);
      return false;
    }
    const all = this.aired(list).filter(({ season }) => season > 0);
    return all.length > 0 && all.every((place) => this.record(title, place)?.watched);
  }

  /** Not watched to the end, but some of it was. */
  isUnderWay(title: Title): boolean {
    if (!title.files.length) return this.linkedPlaces(title).length > 0 && !this.isDone(title);
    return !this.isDone(title) && title.files.map((file) => this.recordOf(title, file)).some((record) => record && (record.watched || record.position >= 1 || record.next));
  }

  private isStarted(title: Title, file: TitleFile): boolean {
    const record = this.recordOf(title, file);
    return !!record && (record.watched || record.position > 0 || !!record.next);
  }

  /** Some of it has been watched, or started. */
  hasStarted(title: Title, range: Range): boolean {
    return this.range(title, range).some((file) => this.isStarted(title, file));
  }

  /** The last episode of a season, or the episode itself, when there are others before it. */
  end(title: Title, range: { place: Place } | { season: number }): Place | undefined {
    const places = this.places(title);
    // The seasons before it are there, although their episodes are not known yet.
    const number = 'season' in range ? range.season : range.place.season;
    if (number > 1 && this.canAsk && this.own(title) && !this.lists.has(title.id)) return 'season' in range ? { season: number, episode: Infinity } : range.place;
    const inSeason = 'season' in range ? places.filter(({ season }) => season === range.season) : [];
    const end = 'season' in range ? inSeason[inSeason.length - 1] : range.place;
    const start = 'season' in range ? inSeason[0] : range.place;
    const first = places.find(({ season }) => !season === !end?.season);
    return first && start && (first.season !== start.season || first.episode !== start.episode) ? end : undefined;
  }

  /**
   * The files to change. The last one becomes the newest record, which is where a show carries on: after the last episode that was
   * marked as watched, or at the first one marked as unwatched.
   */
  toMark(title: Title, range: Range, watched: boolean): TitleFile[] {
    const files = this.range(title, range);
    if (!watched) return files.filter((file) => this.isStarted(title, file)).reverse();
    return files.filter((file, index) => !this.recordOf(title, file)?.watched || index === files.length - 1);
  }

  isEpisode(file: string): boolean {
    const known = this.of(file);
    return known?.title.kind === 'show' && known.file.season !== undefined && !!known.file.episodes?.length;
  }

  /** The next episodes of a show, also from other folders. Another file in the same folder comes first for each of them. */
  private episodesAfter({ title, file }: { title: Title; file: TitleFile }): TitleFile[] {
    const places = this.places(title);
    const last = file.episodes![file.episodes!.length - 1];
    const at = places.findIndex(({ season, episode }) => season === file.season && episode === last);
    const next = places
      .slice(at + 1)
      // Specials are listed last, but do not come after the other seasons.
      .filter(({ season }) => !season === !file.season)
      .slice(0, 50)
      .map((place) => this.versions(title, place).find(({ folder }) => folder === file.folder) ?? this.version(title, place));
    return Array.from(new Set(next)).filter((other) => other !== file);
  }

  /** What plays after this file: the next episodes, or the videos after it in its folder, in name order. */
  following(file: string): FileRef[] {
    const known = this.of(file);
    if (!known) return [];
    if (this.isEpisode(file)) return this.episodesAfter(known).map((next) => ({ file: next.file, title: next.title }));
    const all: TitleFile[] = [];
    this.byFile.forEach((other) => {
      if (other.file.folder === known.file.folder) all.push(other.file);
    });
    all.sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
    const at = all.indexOf(known.file) + 1;
    return all.slice(at, at + 50).map((next) => ({ file: next.file, title: next.title }));
  }

  /** The movies and shows watched last, when The Movie Database has them. */
  watchedLast(count: number): Title[] {
    const last: { title: Title; time: number }[] = [];
    for (const title of this.list) {
      if (!/^(movie|show):\d+$/.test(title.id)) continue;
      const seen = title.files.map(({ file }) => this.watched[file]).filter((record) => record && (record.watched || record.position >= 60));
      if (seen.length) last.push({ title, time: Math.max(...seen.map(({ changed }) => changed)) });
    }
    return last.sort((a, b) => b.time - a.time).slice(0, count).map(({ title }) => title);
  }

  /** Which title and episode a file is: one from the library, or a title that plays through an addon's own link. */
  private identity(file: string): { id: string; show?: number; season?: number; episodes?: number[] } | undefined {
    const known = this.of(file);
    if (known) return { id: known.title.id.replace(/@\d+$/, ''), show: this.show(known.title), season: known.file.season, episodes: known.file.episodes };
    const item = linkedItem(file);
    if (!item) return undefined;
    const isShow = item.kind === 'show';
    return { id: `${item.kind}:${item.number}`, show: isShow ? item.number : undefined, season: item.season, episodes: isShow ? [item.episode!] : undefined };
  }

  /** The show's number in The Movie Database. A year can follow it, on a card of its own. */
  private show(title: Title): number | undefined {
    return title.kind === 'show' ? Number(/^show:(\d+)(?:@\d+)?$/.exec(title.id)?.[1]) || undefined : undefined;
  }

  /**
   * Continue Watching: what was started, and the next episode of each show from Trakt's Up Next. Each show has one card, for
   * whatever happened last. The iPad app has the same rules in UpNext.swift.
   */
  shelf(cards: Card[], upNext?: NextCard[]): ShelfItem[] {
    const started = this.continuing(cards);
    if (!upNext) return started.map((card) => ({ card }));
    const shows = new Map<number, Title[]>();
    for (const title of this.list) {
      const number = this.show(title);
      if (number) shows.set(number, [...(shows.get(number) ?? []), title]);
    }
    const isDone = (file: string, since: number) => !!this.watched[file]?.watched && this.watched[file].changed > since;
    const wanted = new Map<number, NextCard>();
    for (const next of upNext) {
      // Trakt hears of an episode a moment after it was finished here.
      const isFinished = shows.get(next.show)?.some((title) =>
        this.versions(title, next).some(({ file }) => isDone(file, next.time))) || isDone(linkFile({ kind: 'show', number: next.show, season: next.season, episode: next.episode }), next.time);
      if (!isFinished) wanted.set(next.show, next);
    }
    const all: { item: ShelfItem; time: number }[] = [];
    const seen = new Set<number>();
    for (const card of started) {
      const known = this.identity(card.file);
      const number = known?.show;
      if (known && number) {
        if (seen.has(number)) continue;
        const next = wanted.get(number);
        const isSame = next && known.season === next.season && known.episodes?.includes(next.episode);
        if (next && !isSame && next.time > card.changed) continue;
        seen.add(number);
      }
      all.push({ item: { card }, time: card.changed });
    }
    wanted.forEach((next, number) => {
      if (seen.has(number)) return;
      const title = shows.get(number)?.find((other) => this.versions(other, next).length);
      all.push({ item: { next, known: title && { title, file: this.version(title, next) } }, time: next.time });
    });
    return all.sort((a, b) => b.time - a.time).slice(0, SHELF).map(({ item }) => item);
  }

  /** Each movie or show once. A file that was started is left out once another version of it was watched later. */
  continuing(cards: Card[]): Card[] {
    const seen = new Set<string>();
    return cards.filter((card) => {
      const known = this.of(card.file);
      const id = this.identity(card.file)?.id;
      const item = linkedItem(card.file);
      const other = item && this.get(id!);
      if (other && this.latest(other, item!.kind === 'show' ? { season: item!.season!, episode: item!.episode! } : undefined) !== card.file) return false;
      if (!known) {
        // Once there is a library, a video outside it can no longer be played, or was only a test. An addon's link still can.
        if (!id) return !this.list.length;
        if (seen.has(id)) return false;
        seen.add(id);
        return true;
      }
      if (known.title.kind === 'folder') return true;
      const { title, file } = known;
      const place = file.season === undefined ? undefined : { season: file.season, episode: file.episodes![0] };
      if (this.record(title, place) !== this.watched[card.file] || seen.has(id!)) return false;
      seen.add(id!);
      return true;
    });
  }
}

/** When an episode that is not out yet comes out, in the TV's time zone. Undefined once it is out. UpNext.swift has the same rules. */
export function releaseText(release: Release | undefined, now = Date.now()): string | undefined {
  if (!release) return undefined;
  const two = (value: number) => String(value).padStart(2, '0');
  const day = (date: Date, mark: string) => [date.getFullYear(), two(date.getMonth() + 1), two(date.getDate())].join(mark);
  if (release.time) {
    const date = new Date(release.time);
    return release.time <= now ? undefined : `Releasing on ${day(date, '/')} at ${two(date.getHours())}:${two(date.getMinutes())}`;
  }
  if (!release.day) return 'Release date not known';
  return release.day <= day(new Date(now), '-') ? undefined : `Releasing on ${release.day.replace(/-/g, '/')}`;
}
