import type { ExploreQuery } from '../../../shared/internal';
import type { Title } from '../../../shared/protocol';
import { decades } from './explore';
import type { Titles } from './titles';

/** Which titles of the library to show. The iPad app has the same choices in TitleFilter.swift. */
export interface Filter {
  genre?: string;
  decade?: number;
  theme?: string;
  rating?: number;
  language?: string;
  state?: 'unwatched' | 'started' | 'watched';
  /** Only what was not found in The Movie Database. */
  details?: 'without';
}

/** One button above the posters, and the list it opens. */
export interface Choice<Values> {
  id: keyof Values & string;
  name: string;
  /** What the button says when nothing is chosen, as in the list. */
  all: string;
  options: { value: any; name: string }[];
}

const RATINGS = [8, 7, 6, 5];
const MOST_THEMES = 60;
/** Themes to choose from, by The Movie Database's own names. The iPad app has the same lists in Explore.swift. */
const THEMES = [
  'alien', 'artificial intelligence', 'based on novel or book', 'based on true story', 'christmas', 'coming of age', 'dinosaur', 'dystopia',
  'friendship', 'ghost', 'heist', 'high school', 'magic', 'martial arts', 'monster', 'murder', 'musical', 'ocean', 'pirate',
  'post-apocalyptic future', 'revenge', 'road trip', 'robot', 'serial killer', 'space travel', 'sports', 'spy', 'superhero', 'survival',
  'time travel', 'vampire', 'war', 'world war ii', 'zombie',
];
const LANGUAGES = ['en', 'af', 'zu', 'ar', 'zh', 'da', 'nl', 'fr', 'de', 'hi', 'it', 'ja', 'ko', 'no', 'pl', 'pt', 'ru', 'es', 'sv', 'tr'];

const names = typeof Intl !== 'undefined' && 'DisplayNames' in Intl ? new (Intl as any).DisplayNames(['en'], { type: 'language' }) : null;

/** The name of a language, or its code when there is none. */
export function languageName(code: string): string {
  try {
    return names?.of(code) ?? code;
  } catch {
    // Not a language code, so it is shown as it is.
    return code;
  }
}

const decade = (year?: number) => (year ? Math.floor(year / 10) * 10 : undefined);
const capital = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);
const plain = (all: string[]) => all.map((value) => ({ value, name: capital(value) }));
const years = (all: number[]) => all.map((value) => ({ value, name: `${value}s` }));
const languages = (all: string[]) => all.map((value) => ({ value, name: languageName(value) }));
const ratings = RATINGS.map((value) => ({ value, name: `${value} or higher` }));
const unique = <Value>(all: Value[]): Value[] => Array.from(new Set(all));

export function shows(title: Title, filter: Filter, titles: Titles): boolean {
  if (filter.details && /^(movie|show):\d+/.test(title.id)) return false;
  if (filter.genre && !title.genres?.includes(filter.genre)) return false;
  if (filter.decade && decade(title.year) !== filter.decade) return false;
  if (filter.theme && !title.themes?.includes(filter.theme)) return false;
  if (filter.rating && (title.rating ?? 0) < filter.rating) return false;
  if (filter.language && title.language !== filter.language) return false;
  if (filter.state === 'watched') return titles.isDone(title);
  if (filter.state === 'started') return titles.isUnderWay(title);
  return filter.state !== 'unwatched' || (!titles.isDone(title) && !titles.isUnderWay(title));
}

/** What can be chosen, from what the titles have. */
export function libraryChoices(titles: Title[]): Choice<Filter>[] {
  const all = <Value>(values: (title: Title) => (Value | undefined)[] | undefined) =>
    unique(titles.reduce<Value[]>((list, title) => list.concat((values(title) ?? []).filter((value): value is Value => value !== undefined)), []));
  // Every title has many themes. Only those that several titles share are of use here.
  const counts = new Map<string, number>();
  for (const { themes } of titles) for (const theme of themes ?? []) counts.set(theme, (counts.get(theme) ?? 0) + 1);
  const themes = Array.from(counts).filter(([, count]) => count > 1).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, MOST_THEMES);
  const choices: Choice<Filter>[] = [
    { id: 'genre', name: 'Genre', all: 'All genres', options: plain(all((title) => title.genres).sort()) },
    { id: 'decade', name: 'Year', all: 'Any year', options: years(all((title) => [decade(title.year)]).sort((a, b) => b - a)) },
    { id: 'theme', name: 'Theme', all: 'All themes', options: plain(themes.map(([theme]) => theme).sort()) },
    { id: 'rating', name: 'Rating', all: 'Any rating', options: ratings },
    { id: 'language', name: 'Language', all: 'All languages', options: languages(all((title) => [title.language]).sort()) },
    { id: 'state', name: 'Watched', all: 'Watched or not', options: plain(['unwatched', 'started', 'watched']) },
    { id: 'details', name: 'Details', all: 'With or without details', options: [{ value: 'without', name: 'Without details' }] },
  ];
  return choices.filter(({ options }) => options.length > 0);
}

/** The same for browsing in Explore, where The Movie Database does the filtering. */
export function exploreChoices(genres: { id: number; name: string }[]): Choice<ExploreQuery>[] {
  return [
    { id: 'genre', name: 'Genre', all: 'All genres', options: genres.map(({ id, name }) => ({ value: id, name })) },
    { id: 'decade', name: 'Year', all: 'Any year', options: years(decades()) },
    { id: 'theme', name: 'Theme', all: 'All themes', options: plain(THEMES) },
    { id: 'rating', name: 'Rating', all: 'Any rating', options: ratings },
    { id: 'language', name: 'Language', all: 'All languages', options: languages(LANGUAGES) },
  ];
}
