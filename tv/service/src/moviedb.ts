import { URL } from 'url';
import type { About, ExplorePage, ExploreQuery, SeasonList } from '../../../shared/internal';
import type { Title } from '../../../shared/protocol';
import { providerItems, providerOf } from '../../../shared/providers';
import { fetch } from './fetch';
import type { Item } from './trakt';

const CAST = 6;
const REMEMBER = 200;
/** Seasons that are asked for at the same time. */
const AT_ONCE = 6;
/** Lists such as the most popular titles change every day. */
const LIST_LIFE = 3 * 60 * 60 * 1000;
/** The Movie Database refuses anything further. */
const PAGE_LIMIT = 500;

const PATHS = { movie: 'movie', show: 'tv' };

/** Asks The Movie Database about a title when its page is opened, and for the lists in Explore. */
export class MovieDatabase {
  private known = new Map<string, { reply: any; time: number }>();
  /** The cached lists, which a refresh of Explore fetches again. Title details are kept. */
  private lists = new Set<string>();

  /** Forgets the lists fetched for Explore, so that the next look asks The Movie Database again. */
  clearLists(): void {
    for (const id of this.lists) this.known.delete(id);
    this.lists.clear();
  }

  constructor(private base = 'https://api.themoviedb.org') {}

  async about(id: unknown, season: unknown, key: string): Promise<About> {
    // A year after the number tells two cards of one title apart.
    const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(id)) ?? [];
    if (!key || !kind) return { cast: [], seasons: [], episodes: [] };
    const path = `${kind === 'movie' ? 'movie' : 'tv'}/${number}`;
    const [details, episodes] = await Promise.all([
      this.get(path, key, { append_to_response: kind === 'movie' ? 'credits,release_dates' : 'credits,content_ratings' }),
      kind === 'show' && Number.isInteger(season) ? this.get(`${path}/season/${season}`, key) : undefined,
    ]);
    const ratings = (details?.release_dates ?? details?.content_ratings)?.results ?? [];
    const american = ratings.find((place: any) => place.iso_3166_1 === 'US');
    return {
      overview: details?.overview || undefined,
      minutes: details?.runtime || details?.episode_run_time?.[0] || undefined,
      certificate: american?.rating || american?.release_dates?.map((release: any) => release.certification).find(Boolean) || undefined,
      cast: (details?.credits?.cast ?? []).slice(0, CAST).map((person: any) => String(person.name)),
      seasons: (details?.seasons ?? [])
        .map((season: any) => season.season_number)
        .sort((a: number, b: number) => (a || Infinity) - (b || Infinity)),
      episodes: (episodes?.episodes ?? []).map((episode: any) => ({
        number: episode.episode_number,
        name: episode.name || '',
        overview: episode.overview || '',
        still: episode.still_path || undefined,
        minutes: episode.runtime || undefined,
        aired: episode.air_date || undefined,
      })),
    };
  }

  /** Every episode of a show, by season. Undefined when a part of it could not be read, because then not everything can be marked. */
  async episodes(id: unknown, key: string): Promise<SeasonList[] | undefined> {
    const [, number] = /^show:(\d+)$/.exec(String(id)) ?? [];
    if (!key || !number) return undefined;
    // As for the page of the show, which was often asked for already.
    const details = await this.get(`tv/${number}`, key, { append_to_response: 'credits,content_ratings' });
    if (!Array.isArray(details?.seasons)) return undefined;
    const seasons: number[] = details.seasons.map((season: any) => season?.season_number).filter((season: any) => Number.isInteger(season));
    const all: SeasonList[] = [];
    for (let at = 0; at < seasons.length; at += AT_ONCE) {
      const some = seasons.slice(at, at + AT_ONCE);
      const replies = await Promise.all(some.map((season) => this.get(`tv/${number}/season/${season}`, key)));
      for (const [index, reply] of replies.entries()) {
        if (!Array.isArray(reply?.episodes)) return undefined;
        all.push({ season: some[index], episodes: reply.episodes.map((episode: any) => ({ number: episode.episode_number, aired: episode.air_date || undefined })) });
      }
    }
    return all;
  }

  /** What the local library keeps of a title. Undefined when there is no answer. */
  async title(id: string, key: string): Promise<Partial<Title> | undefined> {
    const [, kind, number] = /^(movie|show):(\d+)$/.exec(id) ?? [];
    if (!key || !kind) return undefined;
    const details = await this.get(`${kind === 'movie' ? 'movie' : 'tv'}/${number}`, key, { append_to_response: 'keywords' });
    if (!details) return undefined;
    return {
      name: details.title || details.name || undefined,
      year: Number(String(details.release_date || details.first_air_date || '').slice(0, 4)) || undefined,
      genres: (details.genres ?? []).map((genre: any) => String(genre.name)),
      rating: details.vote_count ? details.vote_average : undefined,
      poster: details.poster_path || undefined,
      backdrop: details.backdrop_path || undefined,
      language: details.original_language || undefined,
      themes: (details.keywords?.keywords ?? details.keywords?.results ?? []).map((theme: any) => String(theme.name)),
    };
  }

  async explore(query: ExploreQuery, page: number, key: string): Promise<ExplorePage> {
    const theme = query.theme ? await this.keyword(query.theme, key) : undefined;
    if (query.theme && !theme) return { titles: [], hasMore: false, genres: [] };
    const { path, items } = request(query, theme);
    const kinds = ['movie', 'show'] as const;
    const [reply, ...lists] = await Promise.all([
      this.get(path, key, { ...items, page: String(page) }, LIST_LIFE, true),
      ...kinds.map((kind) => this.get(`genre/${PATHS[kind]}/list`, key, {}, Infinity, true)),
    ]);
    if (!reply) throw Object.assign(new Error('moviedb'), { code: 'MOVIEDB' });
    const genres = { movie: lists[0]?.genres ?? [], show: lists[1]?.genres ?? [] };
    const titles = (reply.results ?? []).map((item: any): Title | undefined => {
      // Only a search mixes movies, shows and people.
      const kind = query.list !== 'search' ? query.kind : item.media_type === 'movie' ? 'movie' : item.media_type === 'tv' ? 'show' : undefined;
      const name = item.title || item.name;
      if (!kind || !item.id || !name) return undefined;
      return {
        id: `${kind}:${item.id}`,
        kind,
        name,
        year: Number(String(item.release_date || item.first_air_date || '').slice(0, 4)) || undefined,
        genres: (item.genre_ids ?? []).map((id: number) => genres[kind].find((genre: any) => genre.id === id)?.name).filter(Boolean),
        overview: item.overview || undefined,
        rating: item.vote_count ? item.vote_average : undefined,
        poster: item.poster_path || undefined,
        backdrop: item.backdrop_path || undefined,
        added: 0,
        files: [],
      };
    });
    return { titles: titles.filter(Boolean), hasMore: page < Math.min(reply.total_pages ?? 1, PAGE_LIMIT), genres: genres[query.kind] };
  }

  /** Every addon is asked at once, and they all need the same answer. */
  private asking = new Map<string, Promise<string | undefined>>();

  /** The title's IMDb ID, such as `tt0133093`, for addons that do not take The Movie Database's ID. */
  imdb(id: string, key: string): Promise<string | undefined> {
    const waiting = this.asking.get(id);
    if (waiting) return waiting;
    const asked = this.findImdb(id, key);
    this.asking.set(id, asked);
    void asked.then(() => this.asking.delete(id));
    return asked;
  }

  private async findImdb(id: string, key: string): Promise<string | undefined> {
    const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(id)) ?? [];
    if (!key || !kind) return undefined;
    const path = `${kind === 'movie' ? 'movie' : 'tv'}/${number}/external_ids`;
    const reply = await this.get(path, key);
    const found = typeof reply?.imdb_id === 'string' ? reply.imdb_id.trim() : '';
    if (!found) return undefined;
    return /^tt/i.test(found) ? found : `tt${found}`;
  }

  /**
   * The episode after this one, by The Movie Database's season lists. Specials follow specials and the other seasons
   * follow the other seasons. `known` is false when The Movie Database could not be read.
   */
  async next(item: Item | undefined, key: string): Promise<{ known: boolean; next?: { season: number; episode: number } }> {
    if (!item || item.kind !== 'show' || item.season === undefined || !item.episodes.length || !key) return { known: false };
    const number = item.number;
    const last = Math.max(...item.episodes);
    const season = await this.get(`tv/${number}/season/${item.season}`, key);
    if (!season || !Array.isArray(season.episodes)) return { known: false };
    const later = season.episodes.map((episode: any) => episode?.episode_number).filter((value: any) => Number.isInteger(value) && value > last).sort((a: number, b: number) => a - b);
    if (later.length) return { known: true, next: { season: item.season, episode: later[0] } };
    // Nothing comes after the specials, and they do not come after the other seasons.
    if (item.season === 0) return { known: true };
    const details = await this.get(`tv/${number}`, key);
    if (!details || !Array.isArray(details.seasons)) return { known: false };
    const seasons: number[] = details.seasons
      .map((other: any) => other?.season_number)
      .filter((value: any) => Number.isInteger(value) && value > 0 && value > item.season!)
      .sort((a: number, b: number) => a - b);
    for (const value of seasons) {
      const other = await this.get(`tv/${number}/season/${value}`, key);
      if (!other || !Array.isArray(other.episodes)) return { known: false };
      const first: number | undefined = other.episodes
        .map((episode: any) => episode?.episode_number)
        .filter((episode: any) => Number.isInteger(episode))
        .sort((a: number, b: number) => a - b)[0];
      if (first !== undefined) return { known: true, next: { season: value, episode: first } };
    }
    return { known: true };
  }

  /** The number of a theme. */
  private async keyword(name: string, key: string): Promise<number | undefined> {
    const reply = await this.get('search/keyword', key, { query: name }, Infinity, true);
    if (!reply) throw Object.assign(new Error('moviedb'), { code: 'MOVIEDB' });
    const all: { id: number; name: string }[] = reply.results ?? [];
    return (all.find((keyword) => String(keyword.name).toLowerCase() === name.toLowerCase()) ?? all[0])?.id;
  }

  /** Nothing here is needed for playing, so a failure only leaves details out. */
  private async get(path: string, key: string, items: Record<string, string> = {}, life = Infinity, isList = false): Promise<any> {
    const id = `${path}?${JSON.stringify(items)}`;
    const saved = this.known.get(id);
    if (saved && Date.now() - saved.time < life) {
      if (isList) this.lists.add(id);
      return saved.reply;
    }
    const url = new URL(`/3/${path}`, this.base);
    Object.keys(items).forEach((name) => url.searchParams.set(name, items[name]));
    // The long kind of key is sent as a header, the short one in the address.
    const isLong = key.length > 40;
    if (!isLong) url.searchParams.set('api_key', key);
    try {
      const { status, body } = await fetch(url.href, 5 * 1024 * 1024, isLong ? { Authorization: `Bearer ${key}` } : {});
      if (status !== 200) return undefined;
      const reply = JSON.parse(body.toString('utf8'));
      if (this.known.size >= REMEMBER) {
        this.known.clear();
        this.lists.clear();
      }
      this.known.set(id, { reply, time: Date.now() });
      if (isList) this.lists.add(id);
      return reply;
    } catch {
      return undefined;
    }
  }
}

/** A date such as 2026-12-25. */
const day = (after: number) => new Date(Date.now() + after * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);

/** The address and options of a list. */
function request({ list, kind, like, genre, decade, rating, language, provider, text }: ExploreQuery, theme?: number): { path: string; items: Record<string, string> } {
  const type = PATHS[kind];
  if (list === 'trending') return { path: `trending/${type}/week`, items: {} };
  if (list === 'cinemas') return { path: 'movie/now_playing', items: {} };
  if (list === 'rated') return { path: `${type}/top_rated`, items: {} };
  if (list === 'search') return { path: 'search/multi', items: { query: String(text ?? ''), include_adult: 'false' } };
  if (list === 'episodes') return { path: 'tv/on_the_air', items: {} };
  if (list === 'like') return { path: `${type}/${Number(like)}/recommendations`, items: {} };
  const items: Record<string, string> = { sort_by: 'popularity.desc', include_adult: 'false' };
  if (list === 'home') {
    // Digital releases and discs. Dates are for one country, and the United States has the most.
    Object.assign(items, { with_release_type: '4|5', region: 'US', 'release_date.gte': day(-90), 'release_date.lte': day(0) });
  } else if (list === 'soon') {
    Object.assign(items, { 'primary_release_date.gte': day(1), 'primary_release_date.lte': day(120) });
  } else if (list === 'gems') {
    // Well rated, and seen by few.
    Object.assign(items, { sort_by: 'vote_average.desc', 'vote_average.gte': '7.3', 'vote_count.gte': '150', 'vote_count.lte': '900' });
  }
  if (genre) items.with_genres = String(genre);
  if (decade) {
    const date = kind === 'movie' ? 'primary_release_date' : 'first_air_date';
    items[`${date}.gte`] = `${decade}-01-01`;
    items[`${date}.lte`] = `${decade + 9}-12-31`;
  }
  if (theme) items.with_keywords = String(theme);
  if (language) items.with_original_language = language;
  const from = providerOf(provider);
  if (from) Object.assign(items, providerItems(from, kind));
  if (rating) {
    items['vote_average.gte'] = String(rating);
    // A handful of votes says little.
    items['vote_count.gte'] = '50';
  }
  return { path: `discover/${type}`, items };
}
