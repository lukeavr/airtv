import { URL } from 'url';
import type { FailReason } from '../../../shared/protocol';
import { fetch } from './fetch';

const KINDS: Record<string, { path: string; id: string }> = {
  torrent: { path: 'torrents', id: 'torrent_id' },
  usenet: { path: 'usenet', id: 'usenet_id' },
  webdl: { path: 'webdl', id: 'web_id' },
};

/** TorBox's own codes for limits, which are shown as TorBox explains them. */
const LIMITS = ['DAILY_BANDWIDTH_LIMIT_EXCEEDED', 'MONTHLY_LIMIT', 'COOLDOWN_LIMIT', 'PLAN_RESTRICTED_FEATURE', 'RATE_LIMIT_EXCEEDED'];
/** TorBox took the request but would not do it: the torrent itself is refused. */
const REFUSALS = ['BOZO_TORRENT', 'DOWNLOAD_TOO_LARGE', 'MISSING_REQUIRED_OPTION', 'INVALID_HASH', 'MISSING_DATA', 'INVALID_OPTION', 'TOOMANY_OPTIONS', 'TOO_MANY_OPTIONS', 'URL_NOT_ALLOWED', 'BAD_REQUEST', 'DIFF_ISSUE', 'UNSUPPORTED_SITE'];
/** The torrent is already in the account. */
const DUPLICATE = 'DUPLICATE_ITEM';
/** TorBox does not have the torrent in its cache. */
const NOT_CACHED = 'DOWNLOAD_NOT_CACHED';

export class TorBoxError extends Error {
  constructor(readonly reason: FailReason, readonly code: string) {
    super(code);
    this.name = 'TorBoxError';
  }
}

/** A file inside a torrent, as TorBox lists it. */
export interface BoxFile {
  id: number;
  name: string;
  size: number;
  infected?: boolean;
  zipped?: boolean;
}

/** One torrent in the account. */
export interface BoxTorrent {
  id: number;
  name: string;
  hash?: string;
  ready: boolean;
  files: BoxFile[];
}

/** What TorBox answers after a torrent is added. */
export interface BoxAdded {
  id?: number;
  queuedId?: number;
  hash?: string;
  name?: string;
  ready?: boolean;
  files: BoxFile[];
}

const whole = (value: unknown): number | undefined => {
  const number = typeof value === 'number' ? value : typeof value === 'string' && value.trim() ? Number(value) : NaN;
  return Number.isInteger(number) ? number : undefined;
};

/** Reads one torrent from a TorBox reply: a list item, a single item, or `createtorrent`'s data. */
function readTorrent(item: any): BoxTorrent | undefined {
  const source = item?.details && typeof item.details === 'object' ? item.details : item;
  const id = whole(source?.id) ?? whole(source?.torrent_id) ?? whole(item?.torrent_id);
  if (id === undefined) return undefined;
  const files: BoxFile[] = (Array.isArray(source?.files) ? source.files : [])
    .map((file: any) => {
      const fileId = whole(file?.id);
      const name = typeof file?.name === 'string' ? file.name : typeof file?.short_name === 'string' ? file.short_name : '';
      if (fileId === undefined || !name) return undefined;
      return { id: fileId, name, size: whole(file?.size) ?? 0, infected: !!file?.infected, zipped: !!file?.zipped };
    })
    .filter(Boolean);
  const hash = typeof source?.hash === 'string' ? source.hash.toLowerCase() : typeof item?.hash === 'string' ? item.hash.toLowerCase() : undefined;
  return { id, name: typeof source?.name === 'string' ? source.name : String(item?.name ?? ''), hash, ready: source?.download_present === true, files };
}

/** Reads what `createtorrent` answered, including a queued ID. */
export function readAdded(data: unknown): BoxAdded | undefined {
  if (!data || typeof data !== 'object') return undefined;
  const item: any = data;
  const read = readTorrent(item);
  return {
    id: read?.id ?? whole(item.torrent_id),
    queuedId: whole(item.queued_id),
    hash: read?.hash,
    name: read?.name,
    ready: read ? read.ready : undefined,
    files: read?.files ?? [],
  };
}

/** Reads the hashes TorBox says are cached: a list with `format=list`, or a dictionary with `format=object`. */
export function readCached(data: unknown): Set<string> {
  const found = new Set<string>();
  if (Array.isArray(data)) {
    for (const item of data) {
      if (typeof item === 'string') found.add(item.toLowerCase());
      else if (item && typeof item === 'object' && typeof (item as any).hash === 'string') found.add((item as any).hash.toLowerCase());
    }
  } else if (data && typeof data === 'object') {
    for (const [hash, value] of Object.entries(data)) {
      // A hash that is not cached is null or an empty object.
      if (value === null || value === undefined) continue;
      if (typeof value === 'object' && Object.keys(value as object).length === 0) continue;
      found.add(hash.toLowerCase());
    }
  }
  return found;
}

export class TorBox {
  constructor(private base = 'https://api.torbox.app') {}

  /** Asks for a new link to a file, given its permanent ID, such as `torrent:123:4`. */
  async link(file: string, key: string): Promise<string> {
    if (!key) throw new TorBoxError('noKey', 'NO_KEY');
    const [name, id, fileId] = file.split(':');
    const kind = Object.prototype.hasOwnProperty.call(KINDS, name) ? KINDS[name] : undefined;
    if (!kind || !/^\d+$/.test(id ?? '') || !/^\d+$/.test(fileId ?? '')) throw new TorBoxError('gone', 'BAD_ID');
    const url = new URL(`/v1/api/${kind.path}/requestdl`, this.base);
    url.searchParams.set('token', key);
    url.searchParams.set(kind.id, id);
    url.searchParams.set('file_id', fileId);
    let reply: { success?: boolean; error?: string; data?: unknown };
    let status = 0;
    try {
      const response = await fetch(url.href, 1024 * 1024);
      status = response.status;
      reply = JSON.parse(response.body.toString('utf8'));
    } catch (error) {
      throw new TorBoxError('torbox', status ? `HTTP_${status}` : 'NO_ANSWER');
    }
    if (reply.success && typeof reply.data === 'string') return reply.data;
    throw new TorBoxError(reply.error === 'ITEM_NOT_FOUND' ? 'gone' : 'torbox', reply.error ?? `HTTP_${status}`);
  }

  /** Calls TorBox with the key as a bearer header, and returns the `data`. The error code decides what is told. */
  private async api(path: string, key: string, query: [string, string][] = [], send?: { method: string; body: Buffer; type: string }): Promise<any> {
    if (!key) throw new TorBoxError('noKey', 'NO_KEY');
    const url = new URL(`/v1/api/${path}`, this.base);
    for (const [name, value] of query) url.searchParams.append(name, value);
    let response;
    try {
      response = await fetch(url.href, 8 * 1024 * 1024, { Authorization: `Bearer ${key}`, ...(send ? { 'Content-Type': send.type } : {}) }, send ? { method: send.method, body: send.body } : {});
    } catch {
      throw new TorBoxError('torbox', 'NO_ANSWER');
    }
    let reply: { success?: boolean; error?: string; detail?: string; data?: unknown } = {};
    try {
      reply = JSON.parse(response.body.toString('utf8'));
    } catch {
      throw new TorBoxError('torbox', `HTTP_${response.status}`);
    }
    // TorBox's own errors are in the envelope, whatever the status. A 5xx is TorBox's fault, not the request's.
    if (response.status < 500 && reply.success) return reply.data;
    if (response.status >= 500) throw new TorBoxError('torbox', `HTTP_${response.status}`);
    const code = String(reply.error ?? `HTTP_${response.status}`);
    if (code === 'BAD_TOKEN' || code === 'NO_AUTH' || code === 'AUTH_ERROR') throw new TorBoxError('noKey', 'BAD_TOKEN');
    if (code === 'ITEM_NOT_FOUND') throw new TorBoxError('gone', code);
    if (code === DUPLICATE) throw new TorBoxError('refused', code);
    if (code === NOT_CACHED) throw new TorBoxError('noCache', code);
    if (LIMITS.includes(code)) throw new TorBoxError('torbox', code);
    if (REFUSALS.includes(code)) throw new TorBoxError('refused', code);
    throw new TorBoxError('torbox', code);
  }

  /** Which torrent hashes are cached in TorBox. */
  async cached(hashes: string[], key: string): Promise<Set<string>> {
    const unique = Array.from(new Set(hashes.map((hash) => hash.toLowerCase()).filter((hash) => /^[a-f0-9]{40}$/.test(hash))));
    const found = new Set<string>();
    // TorBox takes about 100 hashes in one call.
    for (let at = 0; at < unique.length; at += 100) {
      const some = unique.slice(at, at + 100);
      const data = await this.api('torrents/checkcached', key, [...some.map((hash): [string, string] => ['hash', hash]), ['format', 'list']]);
      for (const hash of readCached(data)) found.add(hash);
    }
    return found;
  }

  /** Adds a torrent by its magnet. `options.cachedOnly` keeps an uncached one out; `options.queued` puts it in the queue. */
  async add(magnet: string, key: string, options: { cachedOnly?: boolean; queued?: boolean; details?: boolean } = {}): Promise<BoxAdded> {
    const boundary = `airtv-${Date.now().toString(16)}`;
    const fields: [string, string][] = [['magnet', magnet]];
    if (options.details !== false) fields.push(['details', 'true']);
    if (options.cachedOnly) fields.push(['add_only_if_cached', 'true']);
    if (options.queued) fields.push(['as_queued', 'true']);
    const parts = fields.map(([name, value]) => Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="${name}"\r\n\r\n${value}\r\n`));
    const body = Buffer.concat([...parts, Buffer.from(`--${boundary}--\r\n`)]);
    const data = await this.api('torrents/createtorrent', key, [], { method: 'POST', body, type: `multipart/form-data; boundary=${boundary}` });
    const added = readAdded(data);
    if (!added) throw new TorBoxError('torbox', 'BAD_REPLY');
    return added;
  }

  /** Starts a queued torrent, moving it into the account's downloads. */
  async startQueued(queuedId: number, key: string): Promise<void> {
    const body = Buffer.from(JSON.stringify({ operation: 'start', queued_id: queuedId }));
    await this.api('queued/controlqueued', key, [], { method: 'POST', body, type: 'application/json' });
  }

  /** One torrent in the account, with its files. `fresh` asks TorBox not to use its saved copy. */
  async torrent(id: number, key: string, fresh = false): Promise<BoxTorrent> {
    const query: [string, string][] = [['id', String(id)]];
    if (fresh) query.push(['bypass_cache', 'true']);
    const data = await this.api('torrents/myitem', key, query);
    const found = data ? readTorrent(data) : undefined;
    if (!found) throw new TorBoxError('gone', 'NOT_FOUND');
    return found;
  }

  /** The torrent in the account with this hash, to use again when TorBox says that it is already there. */
  async torrentByHash(hash: string, key: string, fresh = false): Promise<BoxTorrent | undefined> {
    const wanted = hash.toLowerCase();
    for (let offset = 0; ; offset += 1000) {
      const query: [string, string][] = [['limit', '1000'], ['offset', String(offset)]];
      if (fresh) query.push(['bypass_cache', 'true']);
      const data = await this.api('torrents/mylist', key, query);
      const items: any[] = Array.isArray(data) ? data : [];
      for (const item of items) {
        const found = readTorrent(item);
        if (found?.hash === wanted) return found;
      }
      if (items.length < 1000) return undefined;
    }
  }

  /** Whether the link itself is refused, as opposed to the TV being unable to play the file. */
  async isRefused(link: string): Promise<boolean> {
    const { status } = await fetch(link, 1, { Range: 'bytes=0-0' });
    return status === 401 || status === 403 || status === 404 || status === 410;
  }

  /** Downloads a separate subtitle file. */
  async subtitles(file: string, key: string): Promise<string> {
    const { status, body } = await fetch(await this.link(file, key), 5 * 1024 * 1024);
    if (status !== 200) throw new TorBoxError('link', `HTTP_${status}`);
    return decode(body);
  }
}

/** Reads text as UTF-8, or as Windows-1252 if it is not valid UTF-8. */
export function decode(body: Buffer): string {
  const text = body.toString('utf8');
  const result = text.includes('\ufffd') ? windows1252(body) : text;
  return result.replace(/^\ufeff/, '');
}

// The TV's Node.js has no Windows-1252 decoder. Only bytes 80 to 9F differ from Latin-1.
const HIGH = '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ';
const windows1252 = (body: Buffer): string =>
  body.toString('latin1').replace(/[\u0080-\u009f]/g, (c) => HIGH[c.charCodeAt(0) - 0x80]);
