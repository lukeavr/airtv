import http from 'http';
import https from 'https';
import { URL } from 'url';

const TIME_LIMIT = 15000;

interface Reply {
  status: number;
  body: Buffer;
}

/** Fetches up to `limit` bytes, following redirects. */
export function fetch(address: string, limit: number, headers: http.OutgoingHttpHeaders = {}, hops = 0): Promise<Reply> {
  return new Promise((resolve, reject) => {
    const url = new URL(address);
    const request = (url.protocol === 'http:' ? http : https).get(url, { headers }, (response) => {
      const status = response.statusCode ?? 0;
      const next = response.headers.location;
      if (status >= 300 && status < 400 && next && hops < 5) {
        response.resume();
        clearTimeout(timer);
        fetch(new URL(next, url).href, limit, headers, hops + 1).then(resolve, reject);
        return;
      }
      const parts: Buffer[] = [];
      let size = 0;
      const finish = () => {
        clearTimeout(timer);
        resolve({ status, body: Buffer.concat(parts).slice(0, limit) });
      };
      response.on('data', (part: Buffer) => {
        parts.push(part);
        size += part.length;
        if (size >= limit) {
          finish();
          request.destroy();
        }
      });
      response.on('end', finish);
      response.on('error', reject);
    });
    const timer = setTimeout(() => request.destroy(Object.assign(new Error('timeout'), { code: 'TIMEOUT' })), TIME_LIMIT);
    request.on('error', (error) => {
      clearTimeout(timer);
      reject(error);
    });
  });
}
