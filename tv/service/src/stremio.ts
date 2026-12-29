import { URL } from 'url';
import type { DebridService, StremioAddon, StreamOffer } from '../../../shared/protocol';
import { type BoxFile, TorBox, type BoxTorrent, TorBoxError } from './torbox';
import { fetch, peek } from './fetch';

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
    // An addon's Install button gives the same address with Stremio's own name in front.
    url = new URL(trimmed.replace(/^stremio:\/\//i, 'https://'));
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

/** An address that a video can be asked from. */
function webLink(url: unknown): string | undefined {
  return typeof url === 'string' && /^https?:\/\/[^/]/i.test(url.trim()) ? url.trim() : undefined;
}

/**
 * The torrent's hash and file index from a link that goes through TorBox, so that AirTV can add the torrent by itself:
 * `/resolve/torbox/<key>/<hash>/<name>/<index>/<file>` from Torrentio, and
 * `/streaming_provider/<settings>/playback/torbox/<hash>/…` from MediaFusion. Links for other services are played as they are.
 */
export function resolveLink(url: unknown): { hash: string; fileIndex?: number } | undefined {
  if (typeof url !== 'string' || !url) return undefined;
  let parts: string[];
  try {
    parts = new URL(url).pathname.split('/').filter(Boolean);
  } catch {
    return undefined;
  }
  const fusion = parts.indexOf('streaming_provider');
  if (fusion >= 0) {
    const hash = parts[fusion + 2] === 'playback' && parts[fusion + 3] === 'torbox' ? hexHash(parts[fusion + 4]) : undefined;
    return hash ? { hash } : undefined;
  }
  const at = parts.indexOf('resolve');
  if (at < 0 || parts.length < at + 4 || parts[at + 1] !== 'torbox') return undefined;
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
  const match = /(?:👤|👥|🌱|⇄|seeders?)\s*[:=]?\s*(\d+)/iu.exec(text);
  return match ? Number(match[1]) : undefined;
}

/** Languages by their name, as the flag that Torrentio shows for them. */
const FLAGS: Record<string, string> = {
  english: '🇬🇧', japanese: '🇯🇵', russian: '🇷🇺', italian: '🇮🇹', portuguese: '🇵🇹', spanish: '🇪🇸', latino: '🇲🇽', korean: '🇰🇷', chinese: '🇨🇳',
  taiwanese: '🇹🇼', french: '🇫🇷', german: '🇩🇪', dutch: '🇳🇱', hindi: '🇮🇳', telugu: '🇮🇳', tamil: '🇮🇳', malayalam: '🇮🇳', kannada: '🇮🇳', marathi: '🇮🇳',
  punjabi: '🇮🇳', gujarati: '🇮🇳', bengali: '🇧🇩', polish: '🇵🇱', lithuanian: '🇱🇹', latvian: '🇱🇻', estonian: '🇪🇪', czech: '🇨🇿', slovakian: '🇸🇰', slovak: '🇸🇰',
  slovenian: '🇸🇮', hungarian: '🇭🇺', romanian: '🇷🇴', bulgarian: '🇧🇬', serbian: '🇷🇸', croatian: '🇭🇷', ukrainian: '🇺🇦', greek: '🇬🇷', danish: '🇩🇰',
  finnish: '🇫🇮', swedish: '🇸🇪', norwegian: '🇳🇴', turkish: '🇹🇷', arabic: '🇸🇦', persian: '🇮🇷', hebrew: '🇮🇱', vietnamese: '🇻🇳', indonesian: '🇮🇩',
  malay: '🇲🇾', thai: '🇹🇭', multi: 'Multi Audio', '🌎': 'Multi Audio', '💃🏻': '🇲🇽',
};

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

/** What an addon writes before a stream's subtitles. "Multi Subs" is one of Torrentio's languages instead. */
const SUBTITLE_MARK = /📝|\bsubtitles?:|(?<!multi )\bsubs \//iu;
const LANGUAGE_MARK = /🌐|🌎|🌍|🗣|\blanguages?:/iu;

/** The languages in a part of a line. With `isMarked`, words that are no language are left out; otherwise every word has to be one. */
function readLanguages(text: string, isMarked: boolean): string[] {
  const tokens = text.split(/[/|,+•·]/).map((token) => token.replace(/\uFE0F/g, '').trim()).filter(Boolean).map((token) => FLAGS[token.toLowerCase()] ?? token);
  const isKnown = (token: string) => isFlag(token) || LANGUAGE_LABELS.has(token.toLowerCase());
  if (isMarked) return tokens.filter((token) => isKnown(token) || (isLanguageToken(token) && !/^(?:unknown|n\/a|none)$/i.test(token)));
  // A plain word on its own could be a file name, so one of them has to be a flag or an addon label.
  return tokens.length && tokens.every(isLanguageToken) && tokens.some(isKnown) ? tokens : [];
}

/**
 * The languages of a stream, as flags where they have one. Torrentio and Comet have a line of flags, such as "🇬🇧 / 🇷🇺 / Multi Subs".
 * MediaFusion and AIOStreams put a mark in front, such as "🌐 English + Hindi" or "Languages: English".
 */
export function streamLanguages(title: string): string[] {
  const lines = String(title ?? '').split(/\r?\n/).map((line) => line.trim()).filter(Boolean).reverse();
  for (const line of lines) {
    if (/👤|💾|⚙/u.test(line)) continue;
    const spoken = line.split(SUBTITLE_MARK)[0];
    const found = readLanguages(spoken, false);
    const mark = found.length ? null : LANGUAGE_MARK.exec(spoken);
    const all = mark ? readLanguages(spoken.slice(mark.index + mark[0].length), true) : found;
    if (all.length) return Array.from(new Set(all)).slice(0, 20);
  }
  return [];
}

/**
 * Whether subtitles are known to be available for the stream: `behaviorHints.videoHash` is the file's OpenSubtitles hash, and
 * AIOStreams also names the subtitles in the file. Streams without either get no subtitle mark.
 */
export function hasSubtitles(hints: Record<string, unknown>, text = ''): boolean {
  if (typeof hints.videoHash === 'string' && hints.videoHash.trim() !== '') return true;
  return text.split(/\r?\n/).some((line) => {
    const mark = SUBTITLE_MARK.exec(line);
    return !!mark && readLanguages(line.slice(mark.index + mark[0].length), true).length > 0;
  });
}

function size(text: string, videoSize: unknown): number | undefined {
  if (typeof videoSize === 'number' && videoSize > 0) return videoSize;
  for (const pattern of [/(?:💾|📦|size)\s*[:=]?\s*([\d.,]+)\s*(TB|GB|MB)/iu, /([\d.,]+)\s*(TB|GB|MB)/i]) {
    const match = pattern.exec(text);
    if (!match) continue;
    const number = Number(match[1].replace(',', '.'));
    if (!Number.isFinite(number)) continue;
    const unit = match[2].toUpperCase();
    return Math.round(number * (unit === 'TB' ? 1e12 : unit === 'GB' ? 1e9 : 1e6));
  }
  return undefined;
}

/** A short video or page with which an addon says that something is wrong, such as `/static/exceptions/invalid_config.mp4`. */
export function isNotice(url: string): boolean {
  return /\/(?:static|videos)\/(?:[^?#]*\/)?[a-z0-9_-]+\.mp4(?:[?#]|$)/i.test(url);
}

const lineOf = (text: string) => text.replace(/https?:\/\/\S+/gi, '').split(/\r?\n/).map((line) => line.trim()).filter(Boolean).join(' ').slice(0, 160);

/**
 * What an addon says besides its streams: an error it shows as a stream, and how many streams AirTV has no way to play.
 * Lines without a video that are no error, such as statistics, are left out.
 */
export function streamNotes(body: unknown): string[] {
  const list = Array.isArray((body as any)?.streams) ? (body as any).streams : [];
  const notes = new Set<string>();
  let others = 0;
  for (const item of list) {
    if (!item || typeof item !== 'object' || isPlayable(item)) continue;
    const text = (value: unknown) => (typeof value === 'string' ? value : '');
    const name = text(item.name);
    const says = lineOf(text(item.title) || text(item.description)) || lineOf(name);
    const isError = /[❌⚠🚫]|\berror\b/iu.test(name) || isNotice(text(item.url));
    if (isError) {
      if (says) notes.add(says);
    } else if (item.nzbUrl || item.ytId || item.url || item.rarUrls || item.zipUrls || item['7zipUrls'] || item.tgzUrls || item.tarUrls) others += 1;
  }
  if (others) notes.add(others === 1 ? '1 stream is of a kind that AirTV cannot play.' : `${others} streams are of a kind that AirTV cannot play.`);
  return Array.from(notes).slice(0, 4);
}

/** A torrent, or a link to a video that needs nothing more than the link. */
function isPlayable(item: any): boolean {
  const magnet = typeof item.magnet === 'string' ? item.magnet : undefined;
  if (torrentHash(item.infoHash, magnet)) return true;
  const link = webLink(item.url);
  if (!link || isNotice(link) || /[❌⚠🚫]/u.test(typeof item.name === 'string' ? item.name : '')) return false;
  // Neither the TV's player nor a handoff can send an addon's own headers along.
  const headers = item.behaviorHints?.proxyHeaders?.request;
  return !(headers && typeof headers === 'object' && Object.keys(headers).length);
}

/**
 * The debrid service a stream plays through. A torrent goes to TorBox. For a link it is in the address, as with Torrentio and
 * MediaFusion, or in the short name that addons put in the stream's name, such as `[RD+]`.
 */
export function streamService(item: any, hasHash: boolean, addon: string): DebridService | undefined {
  if (hasHash) return 'torbox';
  const text = (value: unknown) => (typeof value === 'string' ? value : '');
  const path = /\/(?:resolve|playback|usenet)\/(torbox|realdebrid)\//i.exec(text(item.url))?.[1];
  if (path) return path.toLowerCase() as DebridService;
  const find = (words: string, short: boolean): DebridService | undefined => {
    // "1.2 TB" is a size.
    if (/tor ?box/i.test(words) || (short && /(?:^|[^a-z0-9.])(?<![\d.] ?)(?:TB|TRB)(?![a-z0-9])/.test(words))) return 'torbox';
    if (/real[ -]?debrid/i.test(words) || (short && /(?:^|[^a-z0-9])RD(?![a-z0-9])/.test(words))) return 'realdebrid';
    return undefined;
  };
  return find(text(item.name), true) ?? find(`${text(item.title)}\n${text(item.description)}`, false) ?? find(addon, true);
}

/** Reads an addon's answer to a stream request: torrents, and the addon's own links to a video. */
export function parseStreams(body: unknown, addon: string): StreamOffer[] {
  if (!body || typeof body !== 'object' || !Array.isArray((body as any).streams)) throw new StremioError('badReply');
  const streams: StreamOffer[] = [];
  for (const item of (body as any).streams) {
    if (!item || typeof item !== 'object' || !isPlayable(item)) continue;
    const name = typeof item.name === 'string' ? item.name : '';
    const rawTitle = typeof item.title === 'string' ? item.title : typeof item.description === 'string' ? item.description : '';
    const title = rawTitle.trim();
    const hints = item.behaviorHints && typeof item.behaviorHints === 'object' ? item.behaviorHints : {};
    const fileName = typeof hints.filename === 'string' && hints.filename ? hints.filename : undefined;
    const magnet = typeof item.magnet === 'string' && item.magnet ? item.magnet : undefined;
    const link = resolveLink(item.url);
    const hash = torrentHash(item.infoHash, magnet) ?? link?.hash;
    const languages = streamLanguages(rawTitle);
    const all = [title, name, fileName ?? ''].join(' ');
    // Comet, for one, has a picture in front of the name.
    const firstLine = title.split(/\r?\n/)[0].replace(/^(?:📄|📁|🎬|ℹ)\uFE0F?\s*/u, '').trim();
    // The newer `description` often begins with something else than a name.
    const title2 = (typeof item.title === 'string' ? firstLine || fileName : fileName || firstLine) || name.replace(/\n/g, ' ').trim();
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
      ...(hash
        ? { hash, magnet: magnet ?? magnetLink(hash, fileName ?? title2, trackers.length ? trackers : DEFAULT_TRACKERS) }
        : { link: webLink(item.url) }),
    };
    if (!hash && /[⏳⬇]|\buncached\b|\bdownload\]/iu.test(name)) offer.waits = true;
    const service = streamService(item, !!hash, addon);
    if (service) offer.service = service;
    const seed = seeders(all);
    if (seed !== undefined) offer.seeders = seed;
    if (languages.length) offer.languages = languages;
    if (hasSubtitles(hints, rawTitle)) offer.subtitles = true;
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

const ADDON_LIMIT = 8 * 1024 * 1024;
/** An addon that searches while it is asked can need longer than other services. */
const ADDON_TIME = 30000;

async function getJSON(address: string, path: string): Promise<unknown> {
  let response;
  try {
    response = await fetch(`${address}/${path}`, ADDON_LIMIT, { Accept: 'application/json' }, { time: ADDON_TIME });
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

/** What one addon answers for a title: its streams, and what it says besides them. */
export interface AddonAnswer {
  streams: StreamOffer[];
  notes: string[];
}

/** The streams one addon offers for a title. IMDb's ID first, because every addon knows it; Tmdb's when that gives none. */
export async function addonStreams(addon: StremioAddon, id: string, kind: 'movie' | 'show', season?: number, episode?: number, imdb?: string): Promise<AddonAnswer> {
  const label = addon.name || (() => {
    try {
      return new URL(addon.address).host;
    } catch {
      return '';
    }
  })();
  const ask = async (wanted: string): Promise<AddonAnswer> => {
    const body = await getJSON(addon.address, streamPath(wanted, kind, season, episode));
    return { streams: parseStreams(body, label), notes: streamNotes(body) };
  };
  let first: AddonAnswer | undefined;
  if (imdb) {
    try {
      first = await ask(imdb);
      if (first.streams.length || first.notes.length) return first;
    } catch (error) {
      if (!(error instanceof StremioError) || error.code !== 'notFound') throw error;
    }
  }
  try {
    return await ask(`tmdb:${id}`);
  } catch (error) {
    // Many addons do not know Tmdb's IDs. The empty answer to IMDb's is still a truthful answer.
    if (first) return first;
    if (error instanceof StremioError && ['badReply', 'refused'].includes(error.code)) throw new StremioError('notFound');
    throw error;
  }
}

/** What the list shows for one addon: its streams, and what it says or what went wrong. */
export async function askAddon(addon: StremioAddon, id: string, kind: 'movie' | 'show', season?: number, episode?: number, imdb?: string): Promise<{ streams: StreamOffer[]; problems: string[] }> {
  const label = addon.name || 'An addon';
  try {
    const { streams, notes } = await addonStreams(addon, id, kind, season, episode, imdb);
    return { streams, problems: notes.map((note) => `${label}: ${note}`) };
  } catch (error) {
    const code = error instanceof StremioError ? error.code : 'noAnswer';
    if (code === 'notFound') return { streams: [], problems: [] };
    const text = {
      badUrl: 'That is not an addon address.',
      badManifest: 'This addon did not answer with its name.',
      badReply: 'This addon answered with something else than streams.',
      refused: 'This addon refused the question.',
      noAnswer: 'This addon is not responding.',
    }[code];
    return { streams: [], problems: [`${label}: ${text}`] };
  }
}

/** A stream that TorBox can add. */
export type TorrentOffer = StreamOffer & { hash: string; magnet: string };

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
export async function addStream(box: TorBox, stream: TorrentOffer, key: string, progress: () => void = () => {}, limit = 15 * 60 * 1000): Promise<StreamPlayable> {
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
export async function waitForVideo(box: TorBox, first: BoxTorrent | undefined, stream: TorrentOffer, key: string, limit = 15 * 60 * 1000): Promise<StreamPlayable> {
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

/** The service behind an addon can need a while before it gives the video. */
const FOLLOW_TIME = 60000;
const HOPS = 10;
/** Smaller than this is no movie or episode. */
const SMALLEST = 10_000_000;
/** The videos with which addons say that something is wrong are smaller than this. A larger one with such an address is played. */
const NOTICE_SIZE = 25_000_000;

/**
 * Follows an addon's own link to the address of the video itself. That one goes to the player, and to other devices.
 * An addon answers with a short video of its own when it has no video yet, which must not be played as if it were the movie.
 */
export async function followLink(link: string): Promise<string> {
  const end = Date.now() + FOLLOW_TIME;
  let address = webLink(link);
  if (!address) throw new TorBoxError('ended', 'NO_LINK');
  for (let hop = 0; hop <= HOPS; hop += 1) {
    let reply;
    try {
      reply = await peek(address, Math.max(1, end - Date.now()));
    } catch {
      throw new TorBoxError('ended', 'NO_ANSWER');
    }
    const { status, headers } = reply;
    if (status >= 300 && status < 400 && headers.location) {
      let next: string | undefined;
      try {
        next = webLink(new URL(headers.location, address).href);
      } catch {
        // Handled below.
      }
      if (!next) throw new TorBoxError('ended', 'BAD_REDIRECT');
      address = next;
      continue;
    }
    // A server that takes no ranges can answer 416 for an empty file only.
    if (status !== 200 && status !== 206) throw new TorBoxError('ended', `STATUS_${status}`);
    const size = Number(/\/(\d+)\s*$/.exec(headers['content-range'] ?? '')?.[1] ?? (status === 200 ? headers['content-length'] : undefined));
    const isList = /mpegurl/i.test(headers['content-type'] ?? '');
    if (isNotice(address) ? !(size >= NOTICE_SIZE) : size > 0 && size < SMALLEST && !isList) throw new TorBoxError(/downloading|queued|caching/i.test(address) ? 'waiting' : 'ended', 'NOTICE');
    if (/^(?:text\/html|application\/json)/i.test(headers['content-type'] ?? '')) throw new TorBoxError('ended', 'NOT_A_VIDEO');
    return address;
  }
  throw new TorBoxError('ended', 'REDIRECTS');
}

/** Whether the address of a video no longer works, so that the addon has to be asked for a new one. */
export async function isGone(address: string): Promise<boolean> {
  try {
    const { status } = await peek(address, 15000);
    return [401, 403, 404, 410].includes(status);
  } catch {
    return true;
  }
}
