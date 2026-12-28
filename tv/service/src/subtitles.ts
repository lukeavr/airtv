import type { FoundSubtitle } from '../../../shared/internal';
import { webSubtitle } from '../../../shared/subtitles';
import { parseSrt } from '../../app/src/srt';
import { fetch } from './fetch';
import { errorName, log } from './log';
import { subtitleTimes } from './mkv';
import { decode } from './torbox';
import type { Item } from './trakt';

// Finding and lining up English subtitles. The iPad app has the same rules in WebSubtitles.swift.

/** An English subtitle that the search listed. */
export interface Candidate {
  /** The number of its file at the service. */
  file: string;
  /** The release it was made for. */
  release: string;
}

export interface Alignment {
  /** The share of lines that start when a line of the reference does. */
  score: number;
  shift: number;
  speed: number;
}

/** How many subtitles are downloaded at a time, and how often another few are tried when none of them fit. */
const BATCH = 6;
const BATCHES = 3;
const SHOWN = 5;
/** A forced or broken file holds only a few lines. */
const FEWEST_LINES = 20;
/** Below this share, the subtitle is for another cut or another title. */
const FITS = 0.4;
/** The furthest that subtitles are moved, in seconds. */
const RANGE = 120;
const STEP = 0.05;
const FILM = 24000 / 1001;
const SPEEDS = [1, 25 / FILM, FILM / 25, 24 / FILM, FILM / 24, 25 / 24, 24 / 25];
const REMEMBER = 30;

const words = (name: string): string[] => name.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim().split(' ').filter(Boolean);

const SOURCES: Record<string, string> = {
  bluray: 'disc', bdrip: 'disc', brrip: 'disc', bdremux: 'disc', hddvd: 'disc', web: 'web', webrip: 'web', webdl: 'web', amzn: 'web', nf: 'web',
  atvp: 'web', dsnp: 'web', hmax: 'web', hdtv: 'tv', pdtv: 'tv', dvdrip: 'dvd', dvd: 'dvd',
};
const CUTS = ['extended', 'unrated', 'theatrical', 'remastered', 'uncut', 'imax', 'directors'];

/** How well a release name fits the video's file name. */
export function nameScore(release: string, fileName: string): number {
  const [theirs, ours] = [words(release), words(fileName.replace(/\.[a-z0-9]{2,4}$/i, ''))];
  const source = (list: string[]) => list.map((word) => SOURCES[word]).find(Boolean);
  let score = 0;
  // The group that made a release comes last in its name.
  const group = ours[ours.length - 1];
  if (group && group.length > 2 && theirs.includes(group)) score += 4;
  if (source(theirs) && source(ours)) score += source(theirs) === source(ours) ? 3 : -1;
  for (const cut of CUTS) if (theirs.includes(cut) !== ours.includes(cut)) score -= 2;
  if (theirs.includes('forced')) score -= 10;
  const shared = Array.from(new Set(theirs)).filter((word) => ours.includes(word)).length;
  return score + shared / Math.max(1, ours.length);
}

/** Reads the search's answer: English only, without doubles, with the best names first. */
export function candidates(body: any, fileName: string): Candidate[] {
  const found = new Map<string, Candidate>();
  for (const item of Array.isArray(body?.subtitles) ? body.subtitles : []) {
    if (!['eng', 'en'].includes(String(item?.lang).toLowerCase())) continue;
    const file = /\/file\/(\d{1,15})$/.exec(String(item.url ?? ''))?.[1];
    if (!file || found.has(file)) continue;
    const release = String(item.movieReleaseName || item.subtitleFileName || '').slice(0, 200);
    found.set(file, { file, release });
  }
  return Array.from(found.values())
    .map((candidate, index) => ({ candidate, index, score: nameScore(candidate.release, fileName) }))
    .sort((a, b) => b.score - a.score || a.index - b.index)
    .map(({ candidate }) => candidate);
}

/** How far the closest of `times` is from `time`. */
function difference(times: number[], time: number): number {
  let [low, high] = [0, times.length - 1];
  while (low < high) {
    const middle = (low + high) >> 1;
    if (times[middle] < time) low = middle + 1;
    else high = middle;
  }
  const after = times[low] - time;
  const before = low ? times[low - 1] - time : -Infinity;
  return -before < after ? before : after;
}

/** Finds the one shift and speed that put most lines at the times of the reference. Both lists are sorted. */
export function align(reference: number[], lines: number[]): Alignment {
  let best: Alignment = { score: 0, shift: 0, speed: 1 };
  if (!reference.length || !lines.length) return best;
  const size = Math.round((2 * RANGE) / STEP) + 1;
  for (const speed of SPEEDS) {
    // Every pair of a line and a time votes for the shift between them.
    const votes = new Uint16Array(size);
    let from = 0;
    for (const line of lines) {
      const time = line * speed;
      while (from < reference.length && reference[from] < time - RANGE) from += 1;
      for (let i = from; i < reference.length && reference[i] <= time + RANGE; i += 1) votes[Math.round((reference[i] - time + RANGE) / STEP)] += 1;
    }
    let [most, place] = [-1, 1];
    for (let i = 1; i < size - 1; i += 1) {
      const sum = votes[i - 1] + votes[i] + votes[i + 1];
      if (sum > most) [most, place] = [sum, i];
    }
    let shift = place * STEP - RANGE;
    const near = lines.map((line) => difference(reference, line * speed + shift)).filter((gap) => Math.abs(gap) < 0.3).sort((a, b) => a - b);
    if (near.length) shift += near[near.length >> 1];
    const score = lines.filter((line) => Math.abs(difference(reference, line * speed + shift)) < 0.2).length / lines.length;
    if (score > best.score) best = { score, shift, speed };
  }
  return best;
}

export class Subtitles {
  private known = new Map<string, FoundSubtitle[]>();
  private texts = new Map<string, string>();

  constructor(private search = 'https://opensubtitles-v3.strem.io', private files = 'https://subs5.strem.io') {}

  /** The text of one subtitle, by the number of its file. */
  async text(file: string): Promise<string> {
    const saved = this.texts.get(file);
    if (saved !== undefined) return saved;
    const { status, body } = await fetch(`${this.files}/en/download/subencoding-stremio-utf8/src-api/file/${file}`, 5 * 1024 * 1024);
    if (status !== 200) throw Object.assign(new Error('subtitles'), { code: `STATUS_${status}` });
    const text = decode(body);
    if (this.texts.size >= REMEMBER) this.texts.clear();
    this.texts.set(file, text);
    return text;
  }

  /**
   * English subtitles for a movie or episode that the TV can show, best first. Only the title's IMDb ID and the episode are sent.
   * When the video's index has the times of its own subtitles, only those that fit them are kept, lined up with them.
   */
  async find(item: Item | undefined, imdb: string | undefined, video: { file: string; link: string; name: string; duration: number }): Promise<FoundSubtitle[]> {
    if (!item || !imdb || item.episodes.length > 1) return [];
    const known = this.known.get(video.file);
    if (known) return known;
    const place = item.kind === 'show' ? `:${item.season}:${item.episodes[0]}` : '';
    const { status, body } = await fetch(`${this.search}/subtitles/${item.kind === 'show' ? 'series' : 'movie'}/${imdb}${place}.json`, 2 * 1024 * 1024);
    if (status !== 200) throw Object.assign(new Error('subtitles'), { code: `STATUS_${status}` });
    const all = candidates(JSON.parse(body.toString('utf8')), video.name);
    if (!all.length) return [];
    const reference = await subtitleTimes(video.link).catch((error): number[][] => {
      log(`Subtitle times: ${errorName(error)}`);
      return [];
    });
    const fitting: (FoundSubtitle & { score: number })[] = [];
    const others: { found: FoundSubtitle; isLate: boolean }[] = [];
    for (let batch = 0; batch < BATCHES && !fitting.length; batch += 1) {
      const some = all.slice(batch * BATCH, (batch + 1) * BATCH);
      const texts = await Promise.all(some.map(({ file }) => this.text(file).catch(() => '')));
      some.forEach(({ file, release }, index) => {
        const lines = parseSrt(texts[index]).map(({ start }) => start);
        if (lines.length < FEWEST_LINES) return;
        const best = reference.map((times) => align(times, lines)).sort((a, b) => b.score - a.score)[0];
        if (best && best.score >= FITS) {
          fitting.push({ subtitle: webSubtitle({ file, shift: best.shift, speed: best.speed }), release, isSynced: true, score: best.score });
        } else {
          // Lines after the end of the video belong to a longer cut.
          const isLate = video.duration > 0 && lines[lines.length - 1] > video.duration + 30;
          others.push({ found: { subtitle: webSubtitle({ file, shift: 0, speed: 1 }), release, isSynced: false }, isLate });
        }
      });
      // Without times to compare with, more downloads would not help to choose.
      if (!reference.length && others.length) break;
    }
    fitting.sort((a, b) => b.score - a.score);
    const found = fitting.length
      ? fitting.map(({ score, ...rest }): FoundSubtitle => rest)
      : [...others.filter(({ isLate }) => !isLate), ...others.filter(({ isLate }) => isLate)].map(({ found }) => found);
    log(`Subtitles: ${all.length} listed, ${reference.length} tracks to compare with, ${fitting.length} fit`);
    if (this.known.size >= REMEMBER) this.known.clear();
    if (found.length) this.known.set(video.file, found.slice(0, SHOWN));
    return found.slice(0, SHOWN);
  }
}
