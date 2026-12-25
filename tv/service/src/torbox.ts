import { URL } from 'url';
import type { FailReason } from '../../../shared/protocol';
import { fetch } from './fetch';

const KINDS: Record<string, { path: string; id: string }> = {
  torrent: { path: 'torrents', id: 'torrent_id' },
  usenet: { path: 'usenet', id: 'usenet_id' },
  webdl: { path: 'webdl', id: 'web_id' },
};

export class TorBoxError extends Error {
  constructor(readonly reason: FailReason, readonly code: string) {
    super(code);
    this.name = 'TorBoxError';
  }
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
