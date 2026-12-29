/** How streams from Stremio addons are shown, shared by the TV and the service. The iPad has the same rules in StremioRules.swift. */

import type { DebridService, StreamOffer } from './protocol';

/** How many languages of one stream are shown beside the peers, before the rest are counted. */
export const SHOWN_LANGUAGES = 3;

/** The languages as the list shows them: the first few, then how many were left out. */
export function languageLine(languages: readonly string[] | undefined): string {
  if (!languages?.length) return '';
  const shown = languages.slice(0, SHOWN_LANGUAGES).join(' ');
  return languages.length > SHOWN_LANGUAGES ? `${shown} +${languages.length - SHOWN_LANGUAGES}` : shown;
}

export const SERVICES: Record<DebridService, string> = { torbox: 'TorBox', realdebrid: 'Real-Debrid' };

/** A stream without a known quality comes last. */
const RANKS = ['4K', '1080p', '720p', 'SD'];

/** The best first: what can play at once, then the highest quality, the most seeders and the largest. */
export function bestFirst(a: StreamOffer, b: StreamOffer): number {
  const rank = ({ quality }: StreamOffer) => {
    const at = RANKS.indexOf(quality.split(', ')[0]);
    return at < 0 ? RANKS.length : at;
  };
  return Number(!!a.waits) - Number(!!b.waits) || rank(a) - rank(b) || (b.seeders ?? -1) - (a.seeders ?? -1) || (b.size ?? 0) - (a.size ?? 0);
}

/** Seconds that another source of the same movie or episode starts earlier, because its opening can have another length. */
const OTHER_SOURCE = 10;

/**
 * Where a file starts: the place where its movie or episode was left, or the beginning when that has been watched. `record` is the newest
 * one of all its sources, and `from` the file that made it. The iPad has the same rule in Positions.swift.
 */
export function startOf(file: string, record: { position: number; watched: boolean } | undefined, from: string | undefined): number {
  if (!record || record.watched) return 0;
  return from === file ? record.position : Math.max(0, record.position - OTHER_SOURCE);
}

/** A movie or episode that plays through an addon's own link. */
export interface LinkedItem {
  kind: 'movie' | 'show';
  number: number;
  season?: number;
  episode?: number;
}

const EPISODES = 100000;

/**
 * The permanent ID of a title that plays through an addon's own link: `link:<number × 2, plus 1 for a show>:<season × 100000 + episode>`.
 * It says which title it is, so another stream of the same title carries on from the same place. `FileID.swift` has the same rule.
 */
export function linkFile({ kind, number, season, episode }: LinkedItem): string {
  return `link:${number * 2 + (kind === 'show' ? 1 : 0)}:${kind === 'show' ? (season ?? 0) * EPISODES + (episode ?? 0) : 0}`;
}

/** The title that such an ID says, or undefined for any other file. */
export function linkedItem(file: string | undefined): LinkedItem | undefined {
  const [, title, place] = /^link:(\d+):(\d+)$/.exec(file ?? '') ?? [];
  if (!title) return undefined;
  const number = Math.floor(Number(title) / 2);
  if (Number(title) % 2 === 0) return { kind: 'movie', number };
  return { kind: 'show', number, season: Math.floor(Number(place) / EPISODES), episode: Number(place) % EPISODES };
}
