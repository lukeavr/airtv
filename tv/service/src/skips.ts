import type { SkipPart } from '../../../shared/internal';
import { fetch } from './fetch';
import { errorName, log } from './log';
import type { Item } from './trakt';

const KINDS: SkipPart['kind'][] = ['recap', 'intro', 'preview', 'credits'];
/** Seconds. Shorter parts are not worth a button. */
const SHORTEST = 5;
/** What is left after the credits is only the end of the file. */
const ENDING = 15;
const REMEMBER = 50;

/** Asks TheIntroDB where the intro, recap and credits are. The iPad app has the same rules in SkipPart.swift. */
export class Skips {
  private known = new Map<string, SkipPart[]>();

  constructor(private base = 'https://api.theintrodb.org') {}

  /** Only the title's number, the episode and the length are sent. Empty when nobody has added times yet. */
  async parts(item: Item | undefined, duration: number): Promise<SkipPart[]> {
    if (!item || item.episodes.length > 1 || !(duration > 0)) return [];
    const place = item.kind === 'show' ? `&season=${item.season}&episode=${item.episodes[0]}` : '';
    const path = `/v4/media?tmdb_id=${item.number}${place}&duration_ms=${Math.round(duration * 1000)}`;
    const known = this.known.get(path);
    if (known) return known;
    try {
      const { status, body } = await fetch(this.base + path, 1024 * 1024, { 'User-Agent': 'AirTV' });
      if (status !== 200 && status !== 404) throw Object.assign(new Error('skips'), { code: `HTTP_${status}` });
      const parts = status === 200 ? read(JSON.parse(body.toString('utf8')), duration) : [];
      if (this.known.size >= REMEMBER) this.known.clear();
      // Times can be added later, so only what was found is remembered.
      if (parts.length) this.known.set(path, parts);
      return parts;
    } catch (error) {
      log(`Skip times: ${errorName(error)}`);
      return [];
    }
  }
}

/** A missing start is the start of the video, and a missing end is its end. */
function read(reply: any, duration: number): SkipPart[] {
  const parts: SkipPart[] = [];
  for (const kind of KINDS) {
    for (const times of Array.isArray(reply?.[kind]) ? reply[kind] : []) {
      const [from, to] = [times?.start_ms, times?.end_ms];
      if (!Number.isFinite(from) && !Number.isFinite(to)) continue;
      const start = Math.max(0, (from ?? 0) / 1000);
      const end = Math.min(duration, Number.isFinite(to) ? to / 1000 : duration);
      if (end - start >= SHORTEST) parts.push({ kind, start, end, isLast: end > duration - ENDING });
    }
  }
  return parts.sort((a, b) => a.start - b.start || a.end - b.end);
}
