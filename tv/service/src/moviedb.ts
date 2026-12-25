import { URL } from 'url';
import type { About } from '../../../shared/internal';
import { fetch } from './fetch';

const CAST = 6;
const REMEMBER = 200;

/** Asks The Movie Database about one title at a time, when its page is opened. */
export class MovieDatabase {
  private known = new Map<string, any>();

  constructor(private base = 'https://api.themoviedb.org') {}

  async about(id: unknown, season: unknown, key: string): Promise<About> {
    const [, kind, number] = /^(movie|show):(\d+)$/.exec(String(id)) ?? [];
    if (!key || !kind) return { cast: [], episodes: [] };
    const path = `${kind === 'movie' ? 'movie' : 'tv'}/${number}`;
    const [details, episodes] = await Promise.all([
      this.get(path, key, { append_to_response: kind === 'movie' ? 'credits,release_dates' : 'credits,content_ratings' }),
      kind === 'show' && Number.isInteger(season) ? this.get(`${path}/season/${season}`, key) : undefined,
    ]);
    const ratings = (details?.release_dates ?? details?.content_ratings)?.results ?? [];
    const american = ratings.find((place: any) => place.iso_3166_1 === 'US');
    return {
      minutes: details?.runtime || details?.episode_run_time?.[0] || undefined,
      certificate: american?.rating || american?.release_dates?.map((release: any) => release.certification).find(Boolean) || undefined,
      cast: (details?.credits?.cast ?? []).slice(0, CAST).map((person: any) => String(person.name)),
      episodes: (episodes?.episodes ?? []).map((episode: any) => ({
        number: episode.episode_number,
        name: episode.name || '',
        overview: episode.overview || '',
        still: episode.still_path || undefined,
        minutes: episode.runtime || undefined,
      })),
    };
  }

  /** Nothing here is needed for playing, so a failure only leaves details out. */
  private async get(path: string, key: string, items: Record<string, string> = {}): Promise<any> {
    const saved = this.known.get(path);
    if (saved) return saved;
    const url = new URL(`/3/${path}`, this.base);
    Object.keys(items).forEach((name) => url.searchParams.set(name, items[name]));
    // The long kind of key is sent as a header, the short one in the address.
    const isLong = key.length > 40;
    if (!isLong) url.searchParams.set('api_key', key);
    try {
      const { status, body } = await fetch(url.href, 5 * 1024 * 1024, isLong ? { Authorization: `Bearer ${key}` } : {});
      if (status !== 200) return undefined;
      const reply = JSON.parse(body.toString('utf8'));
      if (this.known.size >= REMEMBER) this.known.clear();
      this.known.set(path, reply);
      return reply;
    } catch {
      return undefined;
    }
  }
}
