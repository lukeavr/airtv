import { URL } from 'url';
import type { StremioAddon, StreamOffer } from '../../../shared/protocol';
import { type BoxFile, TorBox, type BoxTorrent, TorBoxError } from './torbox';
import { fetch } from './fetch';

/**
 * Rules for Stremio addons, shared with the iPad app, which has the same ones in `ios/AirTV/Core/StremioRules.swift`.
 * An addon's address is never logged, and neither is anything it answers with.
 */

/** Trackers added to a magnet that names none, so that TorBox has somewhere to look for peers. */
export const DEFAULT_TRACKERS = [
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'udp://exodus.desync.com:6969/announce',
];

const VIDEO_TYPES = new Set(['mkv', 'mp4', 'm4v', 'mov', 'webm', 'avi', 'ts', 'm2ts', 'mpg', 'mpeg', 'wmv', 'flv']);
const SAMPLE_SIZE = 300_000_000;

/** The addon's address without `manifest.json` or a trailing slash. Undefined when it is not an http(s) address. */
export function normalizeAddon(text: string): string | undefined {
  const trimmed = String(text ?? '').trim();
  if (!trimmed) return undefined;
  let url: URL;
  try {
    url = new URL(trimmed);
  } catch {
    return undefined;
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return undefined;
  if (!url.hostname) return undefined;
  url.hash = '';
  let path = url.pathname.replace(/\/+$/, '');
  if (path.endsWith('/manifest.json')) path = path.slice(0, -'/manifest.json'.length);
  path = path.replace(/\/+$/, '');
  url.pathname = path || '/';
  const address = url.href.replace(/\/+$/, '');
  return address;
}

/** Such as `stream/movie/tmdb:603.json`, or `stream/series/tt123:1:2.json`. */
export function streamPath(id: string, kind: 'movie' | 'show', season?: number, episode?: number): string {
  const type = kind === 'movie' ? 'movie' : 'series';
  let wanted = id;
  if (season !== undefined) {
    wanted += `:${season}`;
    if (episode !== undefined) wanted += `:${episode}`;
  }
  return `stream/${type}/${wanted}.json`;
}

/** IMDb's ID as the addon expects it, with `tt` in front. */
export function imdbID(text: string): string | undefined {
  const trimmed = String(text ?? '').trim();
  if (!trimmed) return undefined;
  return /^tt/i.test(trimmed) ? trimmed : `tt${trimmed}`;
}

/** A 40 character hex hash, in lowercase, or undefined. */
export function hexHash(text: string | undefined): string | undefined {
  const lower = String(text ?? '').trim().toLowerCase();
  return /^[a-f0-9]{40}$/.test(lower) ? lower : undefined;
}

/** A 32 character base32 hash, such as magnets sometimes hold, as 40 hex characters. */
export function base32Hash(text: string): string | undefined {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const chars = text.toUpperCase();
  if (chars.length !== 32) return undefined;
  let buffer = 0;
  let bits = 0;
  const bytes: number[] = [];
  for (const char of chars) {
    const index = alphabet.indexOf(char);
    if (index < 0) return undefined;
    buffer = (buffer << 5) | index;
    bits += 5;
    while (bits >= 8) {
      bits -= 8;
      bytes.push((buffer >> bits) & 0xff);
    }
    buffer &= bits === 0 ? 0 : (1 << bits) - 1;
  }
  if (bytes.length !== 20) return undefined;
  return bytes.map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

/** The torrent's hash, in lowercase hex, from `infoHash` or from a magnet's `xt=urn:btih:`. */
export function torrentHash(infoHash: unknown, magnet: unknown): string | undefined {
  const direct = hexHash(typeof infoHash === 'string' ? infoHash : undefined);
  if (direct) return direct;
  if (typeof magnet !== 'string') return undefined;
  const found = /btih:([A-Za-z0-9]+)/i.exec(magnet);
  if (!found) return undefined;
  return hexHash(found[1]) ?? base32Hash(found[1]);
}

/**
 * The torrent's hash and file index from a debrid link, such as
 * `/resolve/torbox/<key>/<hash>/<name>/<index>/<file>`. Torrentio with a TorBox key answers only links.
 */
export function resolveLink(url: unknown): { hash: string; fileIndex?: number } | undefined {
  if (typeof url !== 'string' || !url) return undefined;
  let parts: string[];
  try {
    parts = new URL(url).pathname.split('/').filter(Boolean);
  } catch {
    return undefined;
  }
  const at = parts.indexOf('resolve');
  if (at < 0 || parts.length < at + 4) return undefined;
  let hash: string | undefined;
  try {
    const value = decodeURIComponent(parts[at + 3]);
    hash = hexHash(value) ?? base32Hash(value);
  } catch {
    return undefined;
  }
  if (!hash) return undefined;
  const index = parts[at + 5];
  const fileIndex = index && /^\d+$/.test(index) ? Number(index) : undefined;
  return fileIndex === undefined ? { hash } : { hash, fileIndex };
}

export function magnetLink(hash: string, name: string, trackers: string[]): string {
  const parts = [`xt=urn:btih:${hash.toLowerCase()}`];
  const add = (key: string, value: string) => parts.push(`${key}=${encodeURIComponent(value).replace(/%20/g, '+')}`);
  if (name) add('dn', name);
  for (const tracker of trackers) add('tr', tracker);
  return `magnet:?${parts.join('&')}`;
}

function seeders(text: string): number | undefined {
  const match = /(?:👤|seeders?)\s*[:=]?\s*(\d+)/i.exec(text);
  return match ? Number(match[1]) : undefined;
}

const LANGUAGE_LABELS = new Set(['dubbed', 'multi audio', 'multi subs', 'dual audio']);

/** A flag such as 🇬🇧, made of two regional indicator symbols. */
function isFlag(text: string): boolean {
  const chars = Array.from(text.replace(/\s+/g, ''));
  if (!chars.length || chars.length % 2 !== 0) return false;
  return chars.every((char) => {
    const code = char.codePointAt(0) ?? 0;
    return code >= 0x1f1e6 && code <= 0x1f1ff;
  });
}

function isLanguageToken(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed) return false;
  if (LANGUAGE_LABELS.has(trimmed.toLowerCase()) || isFlag(trimmed)) return true;
  // A language name with no flag in Torrentio's table, such as "afrikaans".
  return /^[A-Za-z][A-Za-z -]{2,20}$/.test(trimmed) && !/\b(?:mkv|mp4|avi|mov|webm|torrent)\b/i.test(trimmed);
}

/** The languages Torrentio names in the last line of a stream's title, such as "🇬🇧 / 🇷🇺 / Multi Subs". */
export function streamLanguages(title: string): string[] {
  const lines = String(title ?? '').split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
  const last = lines[lines.length - 1] ?? '';
  if (!last || last.includes('👤') || last.includes('💾') || last.includes('⚙')) return [];
  const tokens = last.split('/').map((token) => token.trim()).filter(Boolean);
  if (!tokens.length || !tokens.every(isLanguageToken)) return [];
  // A plain word on its own could be a file name, so one of them has to be a flag or an addon label.
  if (!tokens.some((token) => isFlag(token) || LANGUAGE_LABELS.has(token.toLowerCase()))) return [];
  return tokens.slice(0, 20);
}

/**
 * Whether subtitles are known to be available for the stream: Torrentio with a TorBox key sets `behaviorHints.videoHash`
 * to the file's OpenSubtitles hash. Streams without it get no subtitle mark.
 */
export function hasSubtitles(hints: Record<string, unknown>): boolean {
  return typeof hints.videoHash === 'string' && hints.videoHash.trim() !== '';
}

function size(text: string, videoSize: unknown): number | undefined {
  if (typeof videoSize === 'number' && videoSize > 0) return videoSize;
  for (const pattern of [/(?:💾|size)\s*[:=]?\s*([\d.,]+)\s*(TB|GB|MB)/i, /([\d.,]+)\s*(TB|GB|MB)/i]) {
    const match = pattern.exec(text);
    if (!match) continue;
    const number = Number(match[1].replace(',', '.'));
    if (!Number.isFinite(number)) continue;
    const unit = match[2].toUpperCase();
    return Math.round(number * (unit === 'TB' ? 1e12 : unit === 'GB' ? 1e9 : 1e6));
  }
  return undefined;
}

/** Reads an addon's answer to a stream request. Only torrents, with an info hash or a debrid resolve link, are kept. */
export function parseStreams(body: unknown, addon: string): StreamOffer[] {
  if (!body || typeof body !== 'object' || !Array.isArray((body as any).streams)) throw new StremioError('badReply');
  const streams: StreamOffer[] = [];
  for (const item of (body as any).streams) {
    if (!item || typeof item !== 'object') continue;
    const name = typeof item.name === 'string' ? item.name : '';
    const rawTitle = typeof item.title === 'string' ? item.title : typeof item.description === 'string' ? item.description : '';
    const title = rawTitle.trim();
    const hints = item.behaviorHints && typeof item.behaviorHints === 'object' ? item.behaviorHints : {};
    const fileName = typeof hints.filename === 'string' && hints.filename ? hints.filename : undefined;
    const magnet = typeof item.magnet === 'string' && item.magnet ? item.magnet : undefined;
    const link = resolveLink(item.url);
    const hash = torrentHash(item.infoHash, magnet) ?? link?.hash;
    if (!hash) continue;
    const languages = streamLanguages(rawTitle);
    const all = [title, name, fileName ?? ''].join(' ');
    const firstLine = title.split(/\r?\n/)[0].trim();
    const title2 = firstLine || fileName || name.replace(/\n/g, ' ').trim();
    if (!title2) continue;
    const trackers = (Array.isArray(item.sources) ? item.sources : [])
      .filter((source: unknown): source is string => typeof source === 'string' && source.startsWith('tracker:'))
      .map((source: string) => source.slice('tracker:'.length).trim())
      .filter(Boolean);
    const fileIndex = Number.isInteger(item.fileIdx) && item.fileIdx >= 0 ? Number(item.fileIdx) : link?.fileIndex;
    const offer: StreamOffer = {
      addon,
      title: title2,
      quality: quality(all),
      hash,
      magnet: magnet ?? magnetLink(hash, fileName ?? title2, trackers.length ? trackers : DEFAULT_TRACKERS),
    };
    const seed = seeders(all);
    if (seed !== undefined) offer.seeders = seed;
    if (languages.length) offer.languages = languages;
    if (hasSubtitles(hints)) offer.subtitles = true;
    const bytes = size(all, hints.videoSize);
    if (bytes !== undefined) offer.size = bytes;
    if (fileIndex !== undefined) offer.fileIndex = fileIndex;
    if (fileName) offer.fileName = fileName;
    streams.push(offer);
  }
  return streams;
}

/** Such as "4K, HDR", the same words as Title.quality in the iPad app. */
export function quality(text: string): string {
  const found: string[] = [];
  const add = (pattern: RegExp, name: string) => {
    if (pattern.test(text)) found.push(name);
  };
  add(/\b(?:2160p|4k|uhd)\b/i, '4K');
  add(/\b1080[pi]\b/i, '1080p');
  add(/\b720p\b/i, '720p');
  add(/\b(?:480p|576p|dvdrip)\b/i, 'SD');
  add(/\b(?:dolby ?vision|dovi)\b|\bdv\b/i, 'Dolby Vision');
  add(/\bhdr(?:10)?\b/i, 'HDR');
  add(/\bremux\b/i, 'Remux');
  add(/\batmos\b/i, 'Atmos');
  return found.join(', ');
}

/** The video to play in a torrent. `fileIndex` is the addon's `fileIdx`, `fileName` its file name. Without either, the largest real video. */
export function pickVideo(files: BoxFile[], fileIndex?: number, fileName?: string): BoxFile | undefined {
  const playable = files.filter((file) => {
    if (file.infected || file.zipped) return false;
    const dot = file.name.lastIndexOf('.');
    return dot >= 0 && VIDEO_TYPES.has(file.name.slice(dot + 1).toLowerCase());
  });
  if (fileName) {
    const base = (path: string) => (path.split('/').pop() ?? path).toLowerCase();
    const wanted = base(fileName);
    const found = playable.find((file) => base(file.name) === wanted || file.name.toLowerCase() === fileName.toLowerCase());
    if (found) return found;
  }
  if (fileIndex !== undefined && files[fileIndex]) {
    const wanted = files[fileIndex];
    const found = playable.find((file) => file.id === wanted.id && file.name === wanted.name);
    if (found) return found;
  }
  const real = playable.filter((file) => !(file.size < SAMPLE_SIZE && /(^|[^a-z0-9])sample([^a-z0-9]|$)/i.test(file.name)));
  const pool = real.length ? real : playable;
  return pool.sort((a, b) => b.size - a.size || b.id - a.id)[0];
}

/** Why an addon did not answer. It never holds the addon's address. */
export class StremioError extends Error {
  constructor(readonly code: 'badUrl' | 'notFound' | 'badManifest' | 'badReply' | 'refused' | 'noAnswer') {
    super(code);
    this.name = 'StremioError';
  }
}

const ADDON_LIMIT = 2 * 1024 * 1024;

async function getJSON(address: string, path: string): Promise<unknown> {
  let response;
  try {
    response = await fetch(`${address}/${path}`, ADDON_LIMIT, { Accept: 'application/json' });
  } catch {
    throw new StremioError('noAnswer');
  }
  if (response.status === 404) throw new StremioError('notFound');
  if (response.status >= 400 && response.status < 500) throw new StremioError('refused');
  if (response.status !== 200) throw new StremioError('noAnswer');
  try {
    return JSON.parse(response.body.toString('utf8'));
  } catch {
    throw new StremioError('badReply');
  }
}

/** The addon's name from its manifest. */
export async function manifestName(address: string): Promise<string> {
  const body = await getJSON(address, 'manifest.json');
  const name = (body as any)?.name;
  if (typeof name !== 'string' || !name) throw new StremioError('badManifest');
  return name;
}

/** The streams one addon offers for a title. Tmdb's ID first; IMDb's when the addon gives none for Tmdb's. */
export async function addonStreams(addon: StremioAddon, id: string, kind: 'movie' | 'show', season?: number, episode?: number, imdb?: string): Promise<StreamOffer[]> {
  const label = addon.name || (() => {
    try {
      return new URL(addon.address).host;
    } catch {
      return '';
    }
  })();
  let fromTmdb: StreamOffer[] = [];
  let tmdbNotFound = false;
  try {
    fromTmdb = parseStreams(await getJSON(addon.address, streamPath(`tmdb:${id}`, kind, season, episode)), label);
  } catch (error) {
    // Torrentio answers an empty list for tmdb: IDs rather than an error, so an empty answer also tries IMDb.
    if (error instanceof StremioError && ['notFound', 'badReply', 'refused'].includes(error.code)) tmdbNotFound = true;
    else throw error;
  }
  if (fromTmdb.length || !imdb) {
    if (!fromTmdb.length && tmdbNotFound) throw new StremioError('notFound');
    return fromTmdb;
  }
  try {
    return parseStreams(await getJSON(addon.address, streamPath(imdb, kind, season, episode)), label);
  } catch (error) {
    // The addon knew neither ID. The empty Tmdb answer is still a truthful answer.
    if (error instanceof StremioError && error.code === 'notFound') return fromTmdb;
    throw error;
  }
}

/** The streams every addon offers, in the order the addons were added, and what went wrong with each. */
export async function allStreams(addons: StremioAddon[], id: string, kind: 'movie' | 'show', season?: number, episode?: number, imdb?: string): Promise<{ streams: StreamOffer[]; problems: string[] }> {
  const results = await Promise.all(addons.map(async (addon) => {
    try {
      return { addon, streams: await addonStreams(addon, id, kind, season, episode, imdb) };
    } catch (error) {
      return { addon, streams: [] as StreamOffer[], problem: error instanceof StremioError ? error.code : 'noAnswer' };
    }
  }));
  const streams: StreamOffer[] = [];
  const problems = new Set<string>();
  for (const result of results) {
    streams.push(...result.streams);
    const label = result.addon.name || 'An addon';
    if (result.problem && result.problem !== 'notFound') {
      const text = {
        badUrl: 'That is not an addon address.',
        badManifest: 'This addon did not answer with its name.',
        badReply: 'This addon answered with something else than streams.',
        refused: 'This addon refused the question.',
        noAnswer: 'This addon is not responding.',
      }[result.problem] ?? 'This addon is not responding.';
      problems.add(`${label}: ${text}`);
    }
  }
  return { streams, problems: Array.from(problems).sort() };
}

/** Adding a stream to TorBox: its torrent ID, and the video file to play once it is ready. */
export interface StreamPlayable {
  torrent: BoxTorrent;
  file: BoxFile;
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * Adds a stream to TorBox and waits until its video can play.
 * A cached torrent is added only if cached and is ready at once. One that is not cached is queued, started,
 * and waited for while TorBox downloads it. `progress` is told when the wait begins.
 */
export async function addStream(box: TorBox, stream: StreamOffer, key: string, progress: () => void = () => {}, limit = 15 * 60 * 1000): Promise<StreamPlayable> {
  if (!key) throw new TorBoxError('noKey', 'NO_KEY');
  const hash = stream.hash.toLowerCase();
  const cached = (await box.cached([hash], key)).has(hash);
  progress();
  let torrent: BoxTorrent | undefined;
  try {
    if (cached) {
      const added = await box.add(stream.magnet, key, { cachedOnly: true, queued: false });
      if (added.id !== undefined) torrent = { id: added.id, name: added.name ?? stream.fileName ?? stream.title, hash: added.hash ?? hash, ready: added.ready === true, files: added.files };
    } else {
      const added = await box.add(stream.magnet, key, { cachedOnly: false, queued: true });
      if (added.queuedId !== undefined) {
        await box.startQueued(added.queuedId, key);
      } else if (added.id !== undefined) {
        torrent = { id: added.id, name: added.name ?? stream.fileName ?? stream.title, hash: added.hash ?? hash, ready: added.ready === true, files: added.files };
      }
    }
  } catch (error: any) {
    // Already in the account, maybe from another app. Find it by its hash and use that.
    if (error?.code !== 'DUPLICATE_ITEM') throw error;
  }
  return waitForVideo(box, torrent, stream, key, limit);
}

/** Waits until a torrent's video file can be played, checking with TorBox a few seconds at a time.
 *  Without a torrent yet, its hash is looked for until TorBox has made it. */
export async function waitForVideo(box: TorBox, first: BoxTorrent | undefined, stream: StreamOffer, key: string, limit = 15 * 60 * 1000): Promise<StreamPlayable> {
  const start = Date.now();
  let torrent = first;
  for (;;) {
    if (!torrent) {
      // A queued torrent gets its ID once TorBox starts it, and an existing one is found again by its hash.
      torrent = await box.torrentByHash(stream.hash, key, true);
    }
    if (torrent) {
      const file = torrent.files.length ? pickVideo(torrent.files, stream.fileIndex, stream.fileName) : undefined;
      if (torrent.ready && file) return { torrent, file };
    }
    if (Date.now() - start > limit) throw new TorBoxError('torbox', 'NO_ANSWER');
    await sleep(2000);
    if (torrent) {
      // TorBox's list is only updated every ten minutes unless it is asked to be fresh.
      torrent = { ...(await box.torrent(torrent.id, key, true)), id: torrent.id };
    }
  }
}
