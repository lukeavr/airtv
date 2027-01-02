// A simulated TV: the built app in Chrome, the built service in Node.js, and a stand-in for TorBox.
import { spawn } from 'node:child_process';
import { createReadStream, mkdtempSync, statSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';
import WebSocket from 'ws';

const root = join(fileURLToPath(import.meta.url), '../../..');
const sample = join(root, '../ios/Fixtures/sample.mkv');
const STUB_PORT = 9100;
const BOX_PORT = 9200;
const MOVIE_PORT = 9201;
const TRAKT_PORT = 9202;
const SKIP_PORT = 9203;
const SUBTITLE_PORT = 9205;
const TWITCH_PORT = 9206;

export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export async function until(what, check, limit = 10000) {
  const end = Date.now() + limit;
  while (Date.now() < end) {
    const value = await check();
    if (value) return value;
    await sleep(50);
  }
  throw new Error(`Timed out waiting for ${what}`);
}

/** TorBox and its file server. Links holding a word in `refused` answer 403. */
export function startTorBox() {
  const box = { refused: new Set(), asked: [], count: 0, delay: 0, slow: 0, cached: new Set(), added: [], torrents: new Map(), queued: new Map() };
  box.server = http
    .createServer(async (request, response) => {
      const url = new URL(request.url, 'http://localhost');
      if (url.pathname.includes('/requestdl')) {
        box.asked.push(url.search);
        box.count += 1;
        const known = url.searchParams.get('token') === 'sample-box-pass' && url.searchParams.get('torrent_id') !== '404';
        const kind = url.searchParams.get('file_id') === '99' ? 'srt' : 'video';
        response.end(
          JSON.stringify(
            known
              ? { success: true, data: `http://localhost:${BOX_PORT}/${kind}/new${box.count}` }
              : { success: false, error: 'ITEM_NOT_FOUND', data: null },
          ),
        );
        return;
      }
      if (url.pathname.startsWith('/v1/api/')) {
        let text = '';
        for await (const part of request) text += part;
        // A slow TorBox, so that the wait can be seen.
        if (box.slow) await new Promise((resolve) => setTimeout(resolve, box.slow));
        const given = url.searchParams.get('token') ?? request.headers.authorization?.replace('Bearer ', '');
        const reply = (body, status = 200) => {
          response.writeHead(status, { 'Content-Type': 'application/json' });
          response.end(JSON.stringify(body));
        };
        if (given !== 'sample-box-pass') return reply({ success: false, error: 'BAD_TOKEN', detail: '', data: null });
        const path = url.pathname;
        if (path === '/v1/api/torrents/checkcached') {
          // Hashes not in `box.cached` are not cached, answered as an empty object (format=object) or left out (format=list).
          const hashes = url.searchParams.getAll('hash').flatMap((value) => value.split(','));
          if (url.searchParams.get('format') === 'list') return reply({ success: true, data: hashes.filter((hash) => box.cached.has(hash.toLowerCase())) });
          const data = {};
          for (const hash of hashes) if (box.cached.has(hash.toLowerCase())) data[hash.toLowerCase()] = { hash: hash.toLowerCase() };
          return reply({ success: true, data });
        }
        if (path === '/v1/api/torrents/createtorrent') {
          const field = (name) => {
            const match = new RegExp(`name="${name}"\\r\\n\\r\\n([^\\r]*)`).exec(text);
            return match?.[1];
          };
          const magnet = field('magnet') ?? '';
          const hash = /btih:([a-zA-Z0-9]+)/.exec(magnet)?.[1]?.toLowerCase();
          const cached = box.cached.has(hash);
          box.added.push({ magnet, cachedOnly: field('add_only_if_cached') === 'true', queued: field('as_queued') === 'true' });
          if (field('add_only_if_cached') === 'true' && !cached) return reply({ success: false, error: 'DOWNLOAD_NOT_CACHED', detail: '', data: null }, 404);
          if ([...box.torrents.values()].some((torrent) => torrent.hash === hash)) return reply({ success: false, error: 'DUPLICATE_ITEM', detail: '', data: null }, 409);
          const id = 100 + box.torrents.size + box.queued.size;
          if (field('as_queued') === 'true') {
            box.queued.set(id, { hash, magnet });
            return reply({ success: true, data: { queued_id: id, hash } });
          }
          // A cached torrent is ready at once, with its files.
          const torrent = { id, name: 'Sample torrent', hash, created_at: '2025-01-01T10:00:00Z', download_present: true, files: cachedFiles(hash) };
          box.torrents.set(id, { ...torrent, queued: false });
          return reply({ success: true, data: { torrent_id: id, hash, name: torrent.name, details: torrent } });
        }
        if (path === '/v1/api/queued/controlqueued') {
          const body = JSON.parse(text || '{}');
          if (body.operation !== 'start') return reply({ success: false, error: 'INVALID_OPTION', detail: '', data: null }, 400);
          const id = body.queued_id;
          const pending = box.queued.get(id);
          box.queued.delete(id);
          if (!box.torrents.has(id)) {
            box.torrents.set(id, { id, name: 'Sample torrent', hash: pending?.hash, created_at: '2025-01-01T10:00:00Z', download_present: true, files: cachedFiles(id), queued: false });
          }
          return reply({ success: true, data: null });
        }
        if (path === '/v1/api/torrents/mylist') {
          const all = Array.from(box.torrents.values());
          return reply({ success: true, data: all });
        }
        if (path === '/v1/api/torrents/myitem') {
          const id = Number(url.searchParams.get('id'));
          const found = box.torrents.get(id);
          if (!found) return reply({ success: true, data: null }, 404);
          return reply({ success: true, data: found });
        }
        return reply({ success: false, error: 'ENDPOINT_NOT_FOUND', detail: '', data: null }, 404);
      }
      if ([...box.refused].some((word) => url.pathname.includes(word))) {
        response.writeHead(403);
        response.end();
        return;
      }
      if (url.pathname.startsWith('/srt')) {
        // "Café" in Windows-1252, which is not valid UTF-8.
        response.end(Buffer.from('1\r\n00:00:01,000 --> 00:04:50,000\r\n<i>Caf\u00e9</i> on the beach\r\n', 'latin1'));
        return;
      }
      if (url.pathname.startsWith('/bad')) {
        response.end('not a video');
        return;
      }
      const { size } = statSync(sample);
      const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
      if (url.pathname.startsWith('/video/large') && request.headers.range === 'bytes=0-0') {
        // As large as a movie, for the question whether an addon's link leads to one.
        response.writeHead(206, { 'Content-Type': 'video/x-matroska', 'Content-Range': 'bytes 0-0/9000000000', 'Content-Length': 1 });
        return response.end('x');
      }
      const from = range ? Number(range[1]) : 0;
      const to = range?.[2] ? Number(range[2]) : size - 1;
      setTimeout(() => {
        response.writeHead(range ? 206 : 200, {
          'Content-Type': 'application/octet-stream',
          'Accept-Ranges': 'bytes',
          'Content-Length': to - from + 1,
          ...(range ? { 'Content-Range': `bytes ${from}-${to}/${size}` } : {}),
        });
        createReadStream(sample, { start: from, end: to }).pipe(response);
      }, box.delay);
    })
    .listen(BOX_PORT);
  return box;
}

/** Twitch. Only the channels in `live` are live. The simulated TV plays a video where a real one plays the list. */
export function startTwitch() {
  const twitch = { live: new Set(['sample_channel']), asked: [], tokens: ['tw-access', 'tw-refresh'], entered: false, spent: [], revoked: [] };
  twitch.server = http
    .createServer(async (request, response) => {
      const url = new URL(request.url, 'http://localhost');
      if (url.pathname === '/gql') {
        let text = '';
        for await (const part of request) text += part;
        const { login } = JSON.parse(text).variables;
        twitch.asked.push({ login, headers: request.headers });
        const pass = login === 'nobody' ? null : { value: `{"channel":"${login}"}`, signature: 'sample' };
        return response.end(JSON.stringify({ data: { streamPlaybackAccessToken: pass } }));
      }
      if (url.pathname.startsWith('/oauth2/') || url.pathname.startsWith('/helix/')) {
        let text = '';
        for await (const part of request) text += part;
        const body = Object.fromEntries(new URLSearchParams(text));
        const answer = (status, reply = {}) => {
          response.writeHead(status);
          response.end(JSON.stringify(reply));
        };
        if (url.pathname === '/oauth2/device') {
          if (body.client_id !== 'sampleclient' || body.scopes !== 'user:read:follows') return answer(400, { message: 'invalid client' });
          return answer(200, { device_code: 'sample-device', user_code: 'ABCDEFGH', interval: 1, expires_in: 1800 });
        }
        if (url.pathname === '/oauth2/token') {
          if (body.grant_type === 'refresh_token') {
            if (body.refresh_token !== twitch.tokens[1] || twitch.spent.includes(body.refresh_token)) return answer(400, { message: 'Invalid refresh token' });
            twitch.spent.push(body.refresh_token);
            twitch.tokens = [`tw-access-${twitch.spent.length}`, `tw-refresh-${twitch.spent.length}`];
          } else if (!twitch.entered) return answer(400, { message: 'authorization_pending' });
          return answer(200, { access_token: twitch.tokens[0], refresh_token: twitch.tokens[1], expires_in: 14000 });
        }
        if (url.pathname === '/oauth2/validate') return answer(200, { user_id: '42', login: 'sample_viewer' });
        if (url.pathname === '/oauth2/revoke') return twitch.revoked.push(body.token), answer(200);
        if (request.headers.authorization !== `Bearer ${twitch.tokens[0]}` || request.headers['client-id'] !== 'sampleclient' || url.searchParams.get('user_id') !== '42') return answer(401);
        return answer(200, { data: [
          { user_login: 'sample_channel', user_name: 'Sample_Channel', game_name: 'Chess', title: 'A long game', viewer_count: 12345, thumbnail_url: 'https://thumb.example/{width}x{height}.jpg' },
          { user_login: 'bad name', user_name: 'Bad' },
        ] });
      }
      const channel = /hls\/(.*)\.m3u8/.exec(url.pathname)?.[1];
      if (url.searchParams.get('sig') !== 'sample' || !twitch.live.has(channel)) {
        response.writeHead(404);
        return response.end('[]');
      }
      return response.end([
        '#EXTM3U',
        '#EXT-X-MEDIA:TYPE=VIDEO,GROUP-ID="480p30",NAME="480p"',
        '#EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2",VIDEO="audio_only"',
        `http://localhost:${TWITCH_PORT}/audio.m3u8`,
        '#EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=852x480,CODECS="avc1.4D401F,mp4a.40.2",FRAME-RATE=30.000',
        `http://localhost:${TWITCH_PORT}/480.m3u8`,
        '#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.64002A,mp4a.40.2",FRAME-RATE=59.940',
        `http://localhost:${TWITCH_PORT}/1080.m3u8`,
      ].join('\n'));
    })
    .listen(TWITCH_PORT);
  return twitch;
}

/** Two video files and a sample, so that the video picker has something to choose from. */
function cachedFiles(seed) {
  return [
    { id: 0, name: 'Sample.torrent/Read me.txt', size: 100, infected: false, zipped: false },
    { id: 1, name: 'Sample.torrent/Video.2160p.HDR.mkv', size: 9e9, infected: false, zipped: false },
    { id: 2, name: 'Sample.torrent/Video.1080p.mkv', size: 3e9, infected: false, zipped: false },
  ];
}

/** A Stremio addon: its manifest and the streams it offers for `tt` IDs. Its own links lead to the video in `leadsTo`. */
export function startStremio(port = 9204, addonName = 'Sample Addon') {
  const addon = { asked: [], streams: {}, port, delay: 0, played: 0, leadsTo: (count) => `http://localhost:${BOX_PORT}/video/large${count}` };
  addon.server = http
    .createServer((request, response) => {
      const url = new URL(request.url, 'http://localhost');
      addon.asked.push(url.pathname);
      if (url.pathname.startsWith('/playback/')) {
        addon.played += 1;
        response.writeHead(302, { Location: addon.leadsTo(addon.played) });
        return response.end();
      }
      const send = (body, status = 200) => {
        response.writeHead(status, { 'Content-Type': 'application/json' });
        response.end(JSON.stringify(body));
      };
      if (url.pathname === '/manifest.json') return send({ id: 'org.sample.addon', name: addonName, version: '1.0.0', resources: ['stream'], types: ['movie', 'series'], idPrefixes: ['tt'] });
      const match = /^\/stream\/(movie|series)\/([^/]+)\.json$/.exec(url.pathname);
      if (!match) return send({}, 404);
      const streams = addon.streams[match[2]];
      if (!streams) return send({ streams: [] });
      return void setTimeout(() => send({ streams }), addon.delay);
    })
    .listen(addon.port);
  return addon;
}

/** The Movie Database, for one show and a few lists. */
export function startMovieDatabase() {
  const movies = { asked: [] };
  movies.server = http
    .createServer((request, response) => {
      const url = new URL(request.url, 'http://localhost');
      const isKnown = url.searchParams.get('api_key') === 'sample-movie-pass';
      const page = Number(url.searchParams.get('page') ?? 1);
      const list = (name, total) => ({
        page,
        total_pages: total,
        results: Array.from({ length: 20 }, (_, index) => ({ id: page * 100 + index, title: `${name} ${page * 100 + index}`, release_date: '1974-05-01', genre_ids: [18], poster_path: `/x${page * 100 + index}.jpg` })),
      });
      movies.asked.push(url.pathname + url.search);
      // A search answers with the titles whose name holds what was typed.
      const query = (url.searchParams.get('query') ?? '').toLowerCase();
      const searched = [
        { id: 7, media_type: 'tv', name: 'Sea Life', first_air_date: '2020-01-01' },
        { id: 1, media_type: 'person', name: 'Sample Actor' },
        { id: 9, media_type: 'tv', name: 'Sea Shore', first_air_date: '1978-01-01', overview: 'A quiet beach.' },
        // Nothing more is known about this one.
        { id: 10, media_type: 'tv', name: 'Low Fog', first_air_date: '1990-01-01' },
        { id: 603, media_type: 'movie', title: 'Sample Matrix', release_date: '1999-03-31' },
      ].filter((item) => (item.title ?? item.name).toLowerCase().includes(query));
      const reply = {
        '/3/genre/movie/list': { genres: [{ id: 18, name: 'Drama' }, { id: 35, name: 'Comedy' }] },
        '/3/genre/tv/list': { genres: [{ id: 16, name: 'Animation' }] },
        '/3/tv/7/recommendations': list('Similar', 1),
        '/3/trending/movie/week': list('Popular', 3),
        '/3/discover/movie': list('Old', 3),
        // Shows have their name in another field.
        '/3/discover/tv': url.searchParams.get('with_networks') ? { ...list('Channel', 1), results: list('Channel', 1).results.map(({ title, ...show }) => ({ ...show, name: title })) } : undefined,
        '/3/search/keyword': { results: [{ id: 1, name: 'time travel movie' }, { id: 4379, name: 'time travel' }] },
        '/3/search/multi': { page: 1, total_pages: 1, results: searched },
        '/3/tv/9': { seasons: [{ season_number: 0 }, { season_number: 1 }], credits: { cast: [] } },
        '/3/tv/9/external_ids': { imdb_id: 'tt0000009' },
        '/3/tv/9/season/1': { episodes: [
          { episode_number: 1, name: 'Low tide', runtime: 30, air_date: '1978-01-01' },
          { episode_number: 2, name: 'High shore', runtime: 30, air_date: '1978-01-08' },
        ] },
        '/3/tv/9/season/0': { episodes: [{ episode_number: 1, name: 'Shore special', runtime: 15, air_date: '1978-02-01' }] },
        '/3/tv/7': {
          episode_run_time: [42],
          credits: { cast: [{ name: 'Sample Actor' }] },
          content_ratings: { results: [{ iso_3166_1: 'US', rating: 'TV-G' }] },
          seasons: [{ season_number: 0 }, { season_number: 1 }, { season_number: 2 }, { season_number: 3 }],
        },
        '/3/tv/7/season/1': { episodes: [
          { episode_number: 1, name: 'Low water', runtime: 40, air_date: '2020-01-01' },
          { episode_number: 2, name: 'Still water', runtime: 40, air_date: '2020-01-08' },
          { episode_number: 3, name: 'Stream only', runtime: 39, air_date: '2020-01-15' },
        ] },
        '/3/tv/7/season/2': { episodes: [
          { episode_number: 1, name: 'High tide', overview: 'The water comes up.', runtime: 41, air_date: '2020-06-01' },
          { episode_number: 2, name: 'Ebb tide', runtime: 42, air_date: '2020-06-08' },
        ] },
        '/3/tv/7/season/3': { episodes: [{ episode_number: 1, name: 'Deep water', runtime: 44, air_date: '2021-05-01' }] },
        '/3/tv/7/season/0': { episodes: [
          { episode_number: 1, name: 'Behind the scenes', runtime: 12, air_date: '2020-02-01' },
          { episode_number: 2, name: 'Holiday special', runtime: 45, air_date: '2020-12-25' },
          { episode_number: 3, name: 'Making of the sea', runtime: 90, air_date: '2021-01-01' },
        ] },
        '/3/movie/603/external_ids': { imdb_id: 'tt0133093' },
        '/3/tv/7/external_ids': { imdb_id: 'tt0000007' },
      }[url.pathname];
      response.writeHead(isKnown && reply ? 200 : 404);
      response.end(JSON.stringify(reply ?? {}));
    })
    .listen(MOVIE_PORT);
  return movies;
}

/** TheIntroDB, SkipDB and IntroDB. Videos in the tests are 300 seconds long. */
export function startSkips() {
  const skips = { asked: [], reply: null, others: [], skipDB: null, introDB: null };
  skips.server = http
    .createServer((request, response) => {
      const isMain = request.url.startsWith('/v4/');
      const reply = isMain ? skips.reply : request.url.startsWith('/skipdb/') ? skips.skipDB : skips.introDB;
      (isMain ? skips.asked : skips.others).push(request.url);
      response.writeHead(reply ? 200 : 404);
      response.end(JSON.stringify(reply ?? { error: 'Not found' }));
    })
    .listen(SKIP_PORT);
  return skips;
}

/** The search for subtitles, and its files. Files are lists of start times in seconds; each line says its own place in the list. */
export function startSubtitles() {
  const subtitles = { asked: [], listed: [], files: {}, down: false };
  const clock = (time) => new Date(time * 1000).toISOString().slice(11, 23).replace('.', ',');
  subtitles.server = http
    .createServer((request, response) => {
      subtitles.asked.push(request.url);
      const file = subtitles.files[/\/file\/(\d+)$/.exec(request.url)?.[1]];
      const found = request.url.startsWith('/subtitles/') || file;
      response.writeHead(subtitles.down ? 503 : found ? 200 : 404);
      if (file) response.end(file.map((time, index) => `${index + 1}\r\n${clock(time)} --> ${clock(time + 2)}\r\nWords ${index}\r\n`).join('\r\n'));
      else response.end(JSON.stringify({ subtitles: subtitles.listed }));
    })
    .listen(SUBTITLE_PORT);
  return subtitles;
}

/** Trakt, for one account. A refresh token works once. */
export function startTrakt() {
  const trakt = { asked: [], plays: [], places: [], showing: null, tokens: ['access-1', 'refresh-1'], down: false };
  const describe = ({ movie, show, episode }) => ({ movie, show, episode });
  trakt.server = http
    .createServer(async (request, response) => {
      let text = '';
      for await (const part of request) text += part;
      const body = text ? JSON.parse(text) : {};
      const { pathname } = new URL(request.url, 'http://localhost');
      const answer = (status, reply = {}) => {
        response.writeHead(status);
        response.end(status === 204 ? undefined : JSON.stringify(reply));
      };
      trakt.asked.push(`${request.method} ${pathname}`);
      if (trakt.down) return answer(503);
      if (pathname === '/oauth/token') {
        if (body.refresh_token !== trakt.tokens[1] || body.client_id !== 'sample-client') return answer(400, { error: 'invalid_grant' });
        const number = trakt.asked.length;
        trakt.tokens = [`access-${number}`, `refresh-${number}`];
        return answer(200, { access_token: trakt.tokens[0], refresh_token: trakt.tokens[1], expires_in: 604800 });
      }
      if (pathname === '/oauth/revoke') return answer(200);
      if (request.headers.authorization !== `Bearer ${trakt.tokens[0]}` || request.headers['trakt-api-key'] !== 'sample-client') return answer(401);
      if (pathname.startsWith('/scrobble/')) {
        const place = { ...describe(body), id: trakt.asked.length, progress: body.progress };
        trakt.showing = pathname.endsWith('start') ? place : null;
        trakt.places = trakt.showing ? [] : [place];
        return answer(201);
      }
      if (request.method === 'DELETE') {
        trakt.places = trakt.places.filter(({ id }) => id !== Number(pathname.split('/').pop()));
        return answer(204);
      }
      if (pathname === '/sync/history') {
        for (const { ids, watched_at } of body.movies ?? []) trakt.plays.push({ movie: { ids }, watched_at });
        for (const { ids, seasons } of body.shows ?? []) {
          for (const { number: season, episodes } of seasons) {
            for (const { number, watched_at } of episodes) trakt.plays.push({ show: { ids }, episode: { season, number }, watched_at });
          }
        }
        return answer(201);
      }
      const isMovies = pathname.endsWith('/movies');
      return answer(200, (pathname.includes('history') ? trakt.plays : trakt.places).filter(({ movie }) => !!movie === isMovies));
    })
    .listen(TRAKT_PORT);
  return trakt;
}

export const link = (name) => `http://localhost:${BOX_PORT}/video/${name}`;
export const badLink = `http://localhost:${BOX_PORT}/bad/file`;

export class SimulatedTV {
  database = join(mkdtempSync(join(tmpdir(), 'airtv-')), 'database.json');
  luna = [];
  errors = [];

  async startService(torbox = `http://localhost:${BOX_PORT}`) {
    this.service = spawn(process.env.TV_NODE ?? process.execPath, [join(root, 'dist/service/service.js')], {
      stdio: ['ignore', 'inherit', 'inherit'],
      env: {
        ...process.env,
        NODE_PATH: join(root, 'test/stub'),
        STUB_PORT: String(STUB_PORT),
        STUB_DATABASE: this.database,
        AIRTV_TORBOX: torbox,
        AIRTV_TRAKT: `http://localhost:${TRAKT_PORT}`,
        AIRTV_SKIPS: `http://localhost:${SKIP_PORT}`,
        AIRTV_SKIPDB: `http://localhost:${SKIP_PORT}/skipdb`,
        AIRTV_INTRODB: `http://localhost:${SKIP_PORT}/introdb`,
        AIRTV_SUBTITLES: `http://localhost:${SUBTITLE_PORT}`,
        AIRTV_TWITCH: `http://localhost:${TWITCH_PORT}`,
        AIRTV_TMDB: `http://localhost:${MOVIE_PORT}`,
      },
    });
    await until('the service', () => this.call('log').then(() => true, () => false));
  }

  async stopService() {
    if (this.service.exitCode !== null) return;
    const closed = new Promise((resolve) => this.service.once('exit', resolve));
    this.service.kill();
    await closed;
  }

  async call(method, params = {}) {
    const reply = await fetch(`http://127.0.0.1:${STUB_PORT}/${method}`, { method: 'POST', body: JSON.stringify(params) });
    return reply.json();
  }

  /** `launch` is what a device gives along when it opens the app. */
  async openApp(launch) {
    this.browser ??= await chromium.launch({
      executablePath: process.env.CHROME ?? '/usr/bin/google-chrome',
      args: ['--no-sandbox', '--autoplay-policy=no-user-gesture-required'],
    });
    this.page = await this.browser.newPage({ viewport: { width: 1920, height: 1080 } });
    const { page } = this;
    page.on('pageerror', (error) => this.errors.push(error.message));
    this.streams = [];
    await page.exposeFunction('lunaCall', async (number, uri, params) => {
      const name = uri.split('/').pop();
      if (!uri.includes('app.airtv.tv.service')) {
        this.luna.push([name, JSON.parse(params)]);
        return '{"returnValue":true}';
      }
      if (name === 'report') {
        // The TV delivers messages in order. Separate requests on a busy computer can overtake each other.
        this.reports = (this.reports ?? Promise.resolve()).then(() => this.call(name, JSON.parse(params))).catch(() => ({ returnValue: false }));
        return JSON.stringify(await this.reports);
      }
      if (!JSON.parse(params).subscribe) return JSON.stringify(await this.call(name, JSON.parse(params)));
      const request = http.request({ port: STUB_PORT, path: `/${name}`, method: 'POST' }, (response) => {
        let rest = '';
        response.on('data', (part) => {
          const lines = (rest + part).split('\n');
          rest = lines.pop();
          for (const line of lines) page.evaluate(([n, l]) => window.lunaReply(n, l), [number, line]).catch(() => {});
        });
      });
      request.on('error', () => {});
      request.end(params);
      this.streams.push(request);
      return null;
    });
    if (launch) await page.addInitScript((params) => (window.webOSSystem = { launchParams: JSON.stringify(params) }), launch);
    await page.addInitScript((stand) => {
      // Chrome does not play Twitch's lists as the TV does.
      const { set: setSource, get: getSource } = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
      Object.defineProperty(HTMLMediaElement.prototype, 'src', { get: getSource, set(value) { window.lastSource = value; setSource.call(this, value.includes('.m3u8') ? stand : value); } });
      const bridges = [];
      window.lunaReply = (number, line) => bridges[number].onservicecallback(line);
      window.PalmServiceBridge = function PalmServiceBridge() {
        const number = bridges.push(this) - 1;
        this.call = (uri, params) => window.lunaCall(number, uri, params).then((reply) => reply && this.onservicecallback(reply));
      };
      Object.defineProperty(HTMLMediaElement.prototype, 'mediaId', { get: () => 'media1' });
      // Chrome ignores LG's start position, so it is applied here. Like the TV, it reports 0 first.
      const set = Element.prototype.setAttribute;
      Element.prototype.setAttribute = function setAttribute(name, value) {
        const match = /mediaOption=(.*)/.exec(name === 'type' ? value : '');
        if (match) {
          const start = JSON.parse(decodeURI(match[1])).option.transmission.playTime.start / 1000;
          window.lastStart = start;
          setTimeout(() => this.parentNode?.addEventListener('loadedmetadata', (event) => (event.target.currentTime = start)));
        }
        set.call(this, name, value);
      };
    }, link('channel'));
    // Plain colours instead of The Movie Database's pictures.
    await page.route('https://image.tmdb.org/**', (route) => {
      const hue = [...route.request().url()].reduce((sum, letter) => (sum * 31 + letter.charCodeAt(0)) % 360, 7);
      const body = `<svg xmlns="http://www.w3.org/2000/svg" width="342" height="342"><linearGradient id="a" x2="1" y2="1"><stop stop-color="hsl(${hue} 45% 45%)"/><stop offset="1" stop-color="hsl(${hue + 50} 45% 18%)"/></linearGradient><rect width="342" height="342" fill="url(#a)"/></svg>`;
      return route.fulfill({ contentType: 'image/svg+xml', body });
    });
    await page.goto(`file://${join(root, 'dist/app/index.html')}`);
  }

  async closeApp() {
    this.streams.forEach((stream) => stream.destroy());
    await this.page.close();
  }

  key(name) {
    return this.page.keyboard.press(name);
  }

  /** Presses one of LG's own buttons, which a normal keyboard does not have. */
  tvKey(keyCode) {
    return this.page.evaluate((code) => {
      for (const type of ['keydown', 'keyup']) document.dispatchEvent(new KeyboardEvent(type, { keyCode: code, bubbles: true }));
    }, keyCode);
  }

  text() {
    return this.page.evaluate(() => document.getElementById('stage').innerText);
  }

  video() {
    return this.page.evaluate(() => {
      const all = document.querySelectorAll('video');
      return { count: all.length, time: all[0]?.currentTime, paused: all[0]?.paused };
    });
  }

  async stop() {
    await this.browser?.close();
    await this.stopService();
  }
}

/** Behaves like the iPad. */
export class Remote {
  received = [];
  number = 0;

  constructor(deviceId = 'ipad', deviceName = 'Sample iPad') {
    Object.assign(this, { deviceId, deviceName });
  }

  async connect() {
    this.socket = new WebSocket('wss://localhost:8766/v1', { rejectUnauthorized: false });
    this.closed = false;
    this.socket.on('message', (data) => this.received.push(JSON.parse(data)));
    this.socket.on('close', () => (this.closed = true));
    await new Promise((resolve, reject) => this.socket.once('open', resolve).once('error', reject));
    this.certificate = this.socket._socket.getPeerCertificate().fingerprint256;
  }

  send(type, body = {}, v = 1) {
    const id = String((this.number += 1));
    this.socket.send(JSON.stringify({ v, type, id, body }));
    return id;
  }

  async reply(type, body, v) {
    const id = this.send(type, body, v);
    return until(`a reply to ${type}`, () => this.received.find((message) => message.id === id));
  }

  /** Waits for a new message that matches. Older ones are dropped. */
  next(type, matches = () => true, limit) {
    return until(
      `a ${type} message`,
      () => {
        const at = this.received.findIndex((message) => message.type === type && matches(message.body));
        return at >= 0 && this.received.splice(0, at + 1).pop().body;
      },
      limit,
    );
  }

  async pair(tv) {
    this.send('pair.start', { deviceId: this.deviceId, deviceName: this.deviceName });
    const code = await until('the code', () => tv.page.evaluate(() => [...document.querySelectorAll('.digit')].map((d) => d.textContent).join('')));
    const reply = await this.reply('pair.code', { code });
    this.secret = reply.body.secret;
    return reply;
  }

  hello(extra = {}) {
    return this.reply('hello', { deviceId: this.deviceId, secret: this.secret, time: Date.now(), lastSync: 0, ...extra });
  }

  close() {
    this.socket.close();
  }
}

export const video = (extra = {}) => ({
  file: 'torrent:1:2',
  link: link('first'),
  title: 'Sample holiday',
  folder: 'Holidays',
  position: 100,
  duration: 300,
  audio: 0,
  subtitle: 'off',
  srt: [{ file: 'torrent:1:99', title: 'English.srt' }],
  next: [{ file: 'torrent:1:3', title: 'Sample holiday, part 2' }],
  tracks: {
    audio: [
      { language: 'en', name: 'Stereo', format: 'AAC' },
      { language: 'af', name: '', format: 'AC-3' },
    ],
    text: [{ language: 'en', name: '', format: 'SRT' }],
  },
  deviceName: 'Sample iPad',
  ...extra,
});
