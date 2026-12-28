import type { ExplorePage, ExploreQuery } from '../../../shared/internal';
import type { Title } from '../../../shared/protocol';
import { call, SERVICE } from './luna';

const LIFE = 3 * 60 * 60 * 1000;

/** `watched` are the titles watched last. */
export const rows = (watched: Title[]): { name: string; query: ExploreQuery }[] => [
  { name: 'Movies people are watching', query: { list: 'trending', kind: 'movie' } },
  { name: 'TV shows people are watching', query: { list: 'trending', kind: 'show' } },
  ...watched.map(({ id, kind, name }) => ({
    name: `Because you watched ${name}`,
    query: { list: 'like' as const, kind: kind as ExploreQuery['kind'], like: Number(id.split(':')[1]) },
  })),
  { name: 'In cinemas', query: { list: 'cinemas', kind: 'movie' } },
  { name: 'New to watch at home', query: { list: 'home', kind: 'movie' } },
  { name: 'Coming soon', query: { list: 'soon', kind: 'movie' } },
  { name: 'New episodes this week', query: { list: 'episodes', kind: 'show' } },
  { name: 'Highest rated movies', query: { list: 'rated', kind: 'movie' } },
  { name: 'Highest rated TV shows', query: { list: 'rated', kind: 'show' } },
  { name: 'Hidden gems: movies', query: { list: 'gems', kind: 'movie' } },
  { name: 'Hidden gems: TV shows', query: { list: 'gems', kind: 'show' } },
];

/** Newest first, back to the 1920s. */
export function decades(): number[] {
  const all: number[] = [];
  for (let decade = Math.floor(new Date().getFullYear() / 10) * 10; decade >= 1920; decade -= 10) all.push(decade);
  return all;
}

/** A list from The Movie Database, fetched page by page. */
export class Shelf {
  titles: Title[] = [];
  hasMore = true;
  hasFailed = false;
  private page = 0;
  private loading?: Promise<void>;
  readonly time = Date.now();

  constructor(private query: ExploreQuery, private explore: Explore) {}

  /** Fetches until there are this many titles, or no more. */
  async fill(count: number): Promise<void> {
    do await (this.loading ??= this.next().finally(() => (this.loading = undefined)));
    while (this.titles.length < count && this.hasMore && !this.hasFailed);
  }

  private async next(): Promise<void> {
    if (!this.hasMore) return;
    const reply: Partial<ExplorePage> = await call(`${SERVICE}/explore`, { query: this.query, page: this.page + 1 });
    this.hasFailed = !reply.titles;
    if (!reply.titles) return;
    this.page += 1;
    this.hasMore = !!reply.hasMore;
    this.explore.genres[this.query.kind] = reply.genres ?? [];
    // A title can move to the next page between two requests.
    for (const title of reply.titles) {
      if (this.titles.some(({ id }) => id === title.id)) continue;
      this.titles.push(title);
      this.explore.seen.set(title.id, title);
    }
  }
}

/** What has been looked at in Explore since AirTV opened. */
export class Explore {
  readonly seen = new Map<string, Title>();
  readonly genres: Record<ExploreQuery['kind'], ExplorePage['genres']> = { movie: [], show: [] };
  private shelves = new Map<string, Shelf>();

  shelf(query: ExploreQuery): Shelf {
    const id = JSON.stringify(query);
    let shelf = this.shelves.get(id);
    if (!shelf || Date.now() - shelf.time > LIFE) {
      shelf = new Shelf(query, this);
      this.shelves.set(id, shelf);
    }
    return shelf;
  }

  /** Forgets the lists that were fetched, so that the next look asks for them again. */
  clear(): void {
    this.shelves.clear();
    this.genres.movie = [];
    this.genres.show = [];
  }
}
