import type { SkipPart } from '../../../shared/internal';
import { fetch } from './fetch';
import { errorName, log } from './log';
import type { Chapter } from './mkv';
import type { Item } from './trakt';

const KINDS: SkipPart['kind'][] = ['recap', 'intro', 'preview', 'credits'];
/** Seconds. Shorter parts are not worth a button. */
const SHORTEST = 5;
/** What is left after the credits is only the end of the file. */
const ENDING = 15;
/** Seconds. A longer chapter is a scene that only sounds like one of these. */
const LONGEST: Record<SkipPart['kind'], number> = { recap: 300, intro: 180, preview: 300, credits: 900 };
const REMEMBER = 50;
/** Milliseconds. After this, whatever has been found is used without the rest. */
const PATIENCE = 6000;

/** What the chapters are called. A movie's first scene is often called "Opening", so fewer names count there. */
const NAMES: Record<SkipPart['kind'], RegExp> = {
  recap: /^(recap|previously( on .*)?|(the )?story so far)$/,
  intro: /^(intro(duction)?|op(ening)?( \d+)?|((opening|main|title) )(credits|titles?|theme|song|sequence)|(theme|title)( song| sequence)?)$/,
  preview: /^(preview|next time( on .*)?|next episode( preview)?)$/,
  credits: /^((the )?((end|ending|closing|final) )?credits|end titles?|outro|ed( \d+)?|(ending|closing)( theme| song)?)$/,
};
const MOVIE_CREDITS = /credits|titles?$|^outro$/;

/** Everything there is to know about a video when looking for its parts. */
export interface SkipQuestion {
  file: string;
  item?: Item;
  duration: number;
  imdb(): Promise<string | undefined>;
  chapters(): Promise<Chapter[]>;
}

/**
 * Finds where the intro, recap and credits are: in the names of the video's own chapters, and at TheIntroDB, SkipDB and
 * IntroDB. The iPad app has the same rules in SkipPart.swift.
 */
export class Skips {
  private known = new Map<string, SkipPart[]>();

  constructor(
    private theIntroDB = 'https://api.theintrodb.org',
    private skipDB = 'https://api.skipdb.tv',
    private introDB = 'https://api.introdb.app',
  ) {}

  /** Only the title's number, the episode and the length are sent. Empty when nobody has added times yet. */
  async parts({ file, item, duration, imdb, chapters }: SkipQuestion): Promise<SkipPart[]> {
    if (!(duration > 0)) return [];
    const key = `${file} ${item?.kind}:${item?.number}:${item?.season}:${item?.episodes} ${Math.round(duration)}`;
    const known = this.known.get(key);
    if (known) return known;

    // A file with two episodes has the times of neither.
    const single = item && item.episodes.length <= 1 ? item : undefined;
    const place = single?.kind === 'show' ? `&season=${single.season}&episode=${single.episodes[0]}` : '';
    let failed = 0;
    const number = single ? imdb().catch(() => undefined) : Promise.resolve(undefined);
    // Without it two databases cannot be asked, so nothing is remembered.
    void number.then((id) => { if (single && !id) failed += 1; });
    // Best first. The chapters belong to this very file, and IntroDB does not know which length its times are for.
    const sources: [string, () => Promise<SkipPart[]>][] = [
      ['chapters', async () => fromChapters(await chapters(), duration, item?.kind === 'show')],
      ['TheIntroDB', async () => (single ? read(await this.ask(`${this.theIntroDB}/v4/media?tmdb_id=${single.number}${place}&duration_ms=${Math.round(duration * 1000)}`), duration) : [])],
      ['SkipDB', async () => {
        const id = await number;
        return id ? readSkipDB(await this.ask(`${this.skipDB}/api/segments?imdb_id=${id}${place}&duration=${Math.round(duration)}`), duration) : [];
      }],
      ['IntroDB', async () => {
        const id = await number;
        // It has no specials.
        if (!id || single?.season === 0) return [];
        return readIntroDB(await this.ask(`${this.introDB}/segments?imdb_id=${id}${place || '&is_movie=true'}`), duration);
      }],
    ];
    const found: SkipPart[][] = sources.map(() => []);
    let waiting = sources.length;
    const all = Promise.all(sources.map(async ([name, look], index) => {
      try {
        found[index] = await look();
      } catch (error) {
        failed += 1;
        log(`Skip times from ${name}: ${errorName(error)}`);
      }
      waiting -= 1;
    }));
    let stop = () => {};
    const enough = new Promise<void>((resolve) => {
      const timer = setTimeout(resolve, PATIENCE);
      stop = () => clearTimeout(timer);
    });
    await Promise.race([all, enough]);
    stop();
    if (!found.some((parts) => parts.length)) await all;

    const { parts, from } = combine(found);
    log(`Skip times: ${parts.map((part, index) => `${part.kind} (${sources[from[index]][0]})`).join(', ') || 'none'}`);
    if (this.known.size >= REMEMBER) this.known.clear();
    // Times can be added later, so only what was found is remembered, and only when every source has answered.
    if (parts.length && !failed && !waiting) this.known.set(key, parts);
    return parts;
  }

  /** Undefined when the title is not known there. */
  private async ask(address: string): Promise<any> {
    const { status, body } = await fetch(address, 1024 * 1024, { 'User-Agent': 'AirTV' });
    if (status === 404) return undefined;
    if (status !== 200) throw Object.assign(new Error('skips'), { code: `HTTP_${status}` });
    return JSON.parse(body.toString('utf8'));
  }
}

/** Takes each kind from the first source that has it. `from` says which one that was. */
export function combine(sources: SkipPart[][]): { parts: SkipPart[]; from: number[] } {
  const chosen: { part: SkipPart; from: number }[] = [];
  sources.forEach((parts, from) => {
    const before = chosen.slice();
    for (const part of parts) {
      // The same moment under another name is a mistake in one of them, and the better source wins.
      const isTaken = before.some(({ part: other }) => {
        const shared = Math.min(part.end, other.end) - Math.max(part.start, other.start);
        return other.kind === part.kind || shared > Math.min(part.end - part.start, other.end - other.start) / 2;
      });
      if (!isTaken) chosen.push({ part, from });
    }
  });
  chosen.sort((a, b) => a.part.start - b.part.start || a.part.end - b.part.end);
  return { parts: chosen.map(({ part }) => part), from: chosen.map(({ from }) => from) };
}

/** A missing start is the start of the video, and a missing end is its end. */
function part(kind: SkipPart['kind'], from: unknown, to: unknown, duration: number): SkipPart[] {
  const isTime = (time: unknown): time is number => typeof time === 'number' && Number.isFinite(time);
  if (!isTime(from) && !isTime(to)) return [];
  const start = Math.max(0, isTime(from) ? from / 1000 : 0);
  const end = Math.min(duration, isTime(to) ? to / 1000 : duration);
  return end - start >= SHORTEST ? [{ kind, start, end, isLast: end > duration - ENDING }] : [];
}

function read(reply: any, duration: number): SkipPart[] {
  return KINDS.flatMap((kind) => (Array.isArray(reply?.[kind]) ? reply[kind] : []).flatMap((times: any) => part(kind, times?.start_ms, times?.end_ms, duration)));
}

/** SkipDB compares the length itself, and says when its times are for another cut. */
export function readSkipDB(reply: any, duration: number): SkipPart[] {
  return KINDS.flatMap((kind) => {
    const times = reply?.segments?.[kind === 'credits' ? 'outro' : kind];
    return times?.match === 'out-of-range' ? [] : part(kind, times?.start_ms, times?.end_ms, duration);
  });
}

/** IntroDB does not know the length. Times that end after the video are for another cut. */
export function readIntroDB(reply: any, duration: number): SkipPart[] {
  return KINDS.flatMap((kind) => {
    const times = reply?.[kind === 'credits' ? 'outro' : kind];
    return times?.end_ms > (duration + ENDING) * 1000 ? [] : part(kind, times?.start_ms, times?.end_ms, duration);
  });
}

/** The parts that the names of the chapters give away. Each chapter ends where the next one starts. */
export function fromChapters(chapters: Chapter[], duration: number, isEpisode: boolean): SkipPart[] {
  const all = chapters.slice().sort((a, b) => a.start - b.start);
  return all.flatMap(({ start, title }, index) => {
    // Such as "03. Opening Credits" or "Intro Start".
    const name = title.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim().replace(/^(chapter )?\d+ (?=\D)/, '').replace(/ start$/, '');
    const kind = KINDS.find((kind) => NAMES[kind].test(name));
    if (!kind || (!isEpisode && !(kind === 'credits' && MOVIE_CREDITS.test(name)))) return [];
    const end = all[index + 1]?.start ?? duration;
    if (end - start > LONGEST[kind] || (kind === 'credits' && start < duration / 2)) return [];
    return part(kind, start * 1000, end * 1000, duration);
  });
}
