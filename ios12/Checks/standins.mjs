// Stand-ins for TorBox, The Movie Database, a Stremio addon and Trakt, with made-up titles that all play the same sample. Used by `ScreenTests`.
import { createReadStream, readFileSync, statSync } from 'node:fs';
import http from 'node:http';

const KEY = 'sample-box-pass';
const sample = new URL('../../ios/Fixtures/sample.mkv', import.meta.url);
const picture = new URL('../../ios/AirTV/Assets.xcassets/AppIcon.appiconset/light.png', import.meta.url);
const { size: sampleSize } = statSync(sample);
const padded = Buffer.concat([readFileSync(sample), Buffer.alloc(6_000_000)]);

const download = (id, name, day, files) => ({
  id, name, created_at: `2025-0${day}-10T10:00:00Z`, download_present: true,
  files: files.map(([path, size], index) => ({ id: index, name: `${name}/${path}`, short_name: path, size, mimetype: '', infected: false, zipped: false })),
});
const episodes = (show, season, count) => Array.from({ length: count }, (_, index) => [`${show}.S0${season}E0${index + 1}.1080p.WEB.x264.mkv`, 1.4e9]);
const lists = {
  torrents: [
    download(1, 'Tide.Pools.S01.1080p', 1, episodes('Tide.Pools', 1, 6)), download(2, 'Tide.Pools.S02.1080p', 2, episodes('Tide.Pools', 2, 4)),
    download(3, 'The.Quiet.Harbour.2019.1080p.x264', 3, [['The.Quiet.Harbour.2019.1080p.x264.mkv', 4e9]]),
    download(4, 'Paper.Lanterns.2021.2160p.HEVC', 4, [['Paper.Lanterns.2021.2160p.HEVC.mp4', 18e9]]),
    download(5, 'Drakensberg holiday', 5, [['Part 1.mkv', 2.1e9], ['Part 2.mkv', 2.4e9], ['Part 2.en.srt', 9000]]),
  ],
  usenet: [], webdl: [],
};
const words = 'A made-up story that is only here to fill a page, with enough words to need more than one line on an iPad that is held upright.';
const titles = [
  { id: 11, media: 'tv', name: 'Tide Pools', first_air_date: '2020-02-01' }, { id: 12, media: 'movie', title: 'The Quiet Harbour', release_date: '2019-05-01' },
  { id: 13, media: 'movie', title: 'Paper Lanterns', release_date: '2021-05-01' },
  { id: 14, media: 'movie', title: 'Far Orchard', release_date: '2022-05-01' },
].map((one) => ({ ...one, original_name: one.name, original_title: one.title, overview: words, genre_ids: [18], vote_average: 7.4, popularity: 9, poster_path: '/a.png', backdrop_path: '/b.png', original_language: 'en' }));

http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  const reply = (body, status = 200) => response.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  // The addon. It knows one movie, which is not in the library.
  if (url.pathname === '/addon/manifest.json') return reply({ id: 'made.up', name: 'Made-up addon', resources: ['stream'], types: ['movie', 'series'] });
  if (url.pathname.startsWith('/addon/')) {
    if (url.pathname !== '/addon/stream/movie/tt0000014.json') return reply({ streams: [] });
    return reply({ streams: [{ name: 'Made-up 1080p', title: 'Far.Orchard.2022.1080p.x264.mkv\n💾 4 GB', url: 'http://localhost:9300/link', behaviorHints: { filename: 'Far.Orchard.2022.1080p.x264.mkv' } }] });
  }
  if (url.pathname === '/link') return response.writeHead(302, { Location: '/padded/14' }).end();
  if (url.pathname.startsWith('/padded/')) {
    // What an addon gives has to be larger than the short videos with which addons say that something is wrong.
    const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
    const from = Number(range?.[1] ?? 0);
    const to = Math.min(range?.[2] ? Number(range[2]) : padded.length - 1, padded.length - 1);
    response.writeHead(range ? 206 : 200, { 'Content-Type': 'video/x-matroska', 'Accept-Ranges': 'bytes', 'Content-Length': to - from + 1, ...(range ? { 'Content-Range': `bytes ${from}-${to}/${padded.length}` } : {}) });
    return response.end(padded.subarray(from, to + 1));
  }
  if (url.pathname.startsWith('/file/')) {
    if (url.pathname.endsWith('-srt')) return response.end('1\n00:00:00,000 --> 00:05:00,000\nA separate subtitle file\n');
    const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
    const from = range ? Number(range[1]) : 0;
    const to = Math.min(range?.[2] ? Number(range[2]) : sampleSize - 1, sampleSize - 1);
    response.writeHead(range ? 206 : 200, { 'Accept-Ranges': 'bytes', 'Content-Length': to - from + 1, ...(range ? { 'Content-Range': `bytes ${from}-${to}/${sampleSize}` } : {}) });
    return createReadStream(sample, { start: from, end: to }).pipe(response);
  }
  const [, , , group, call] = url.pathname.split('/');
  if ((url.searchParams.get('token') ?? request.headers.authorization?.replace('Bearer ', '')) !== KEY) return reply({ success: false, error: 'BAD_TOKEN', data: null }, 403);
  if (group === 'user') return reply({ success: true, data: { id: 1 } });
  if (call === 'mylist') return reply({ success: true, data: lists[group] });
  if (call !== 'requestdl') return reply({}, 404);
  const id = ['torrent_id', 'usenet_id', 'web_id'].map((name) => url.searchParams.get(name)).find(Boolean);
  const name = lists[group].find((item) => String(item.id) === id)?.files[Number(url.searchParams.get('file_id'))]?.name;
  return reply({ success: true, data: `http://localhost:9300/file/${id}${name?.endsWith('.srt') ? '-srt' : ''}` });
}).listen(9300);

http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  const reply = (body) => response.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  if (url.pathname.startsWith('/picture')) {
    response.writeHead(200, { 'Content-Type': 'image/png' });
    return createReadStream(picture).pipe(response);
  }
  const [, , kind, what, third, number] = url.pathname.split('/');
  if (kind === 'genre') return reply({ genres: [{ id: 18, name: 'Drama' }] });
  if (kind === 'search') {
    const wanted = (url.searchParams.get('query') ?? '').toLowerCase();
    return reply({ results: titles.filter((one) => one.media === what && (one.name ?? one.title).toLowerCase() === wanted) });
  }
  const media = kind === 'trending' ? what : kind;
  if (kind === 'trending' || ['top_rated', 'now_playing', 'on_the_air', 'recommendations'].includes(kind === 'tv' || kind === 'movie' ? third ?? what : '') || kind === 'discover') {
    return reply({ page: 1, total_pages: 1, results: titles.filter((one) => one.media === (kind === 'discover' ? what : media)) });
  }
  const title = titles.find((one) => String(one.id) === what);
  if (title && third === 'external_ids') return reply({ imdb_id: `tt${what.padStart(7, '0')}` });
  if (!title) return reply({ images: {} });
  if (third === 'season') {
    return reply({ episodes: Array.from({ length: 6 }, (_, index) => ({ episode_number: index + 1, name: `The tide ${index + 1}`, overview: words, still_path: '/c.png', runtime: 42, air_date: '2020-02-01' })) });
  }
  return reply({
    ...title, genres: [{ id: 18, name: 'Drama' }], runtime: 101, episode_run_time: [42], seasons: [1, 2].map((season_number) => ({ season_number, name: `Season ${season_number}` })),
    credits: { cast: [{ id: 1, name: 'Ann Example', character: 'Mara' }, { id: 2, name: 'Ben Example', character: 'Tom' }], crew: [] }, keywords: { results: [], keywords: [] },
  });
}).listen(9302, () => console.log('Ready'));

// Trakt. It knows a play of the third episode, and remembers what it is told.
const told = [];
http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  const reply = (body, status = 200) => response.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body));
  let text = '';
  request.on('data', (part) => (text += part)).on('end', () => {
    const path = url.pathname.slice(1);
    if (path === 'told') return reply(told);
    if (path === 'oauth/device/code') return reply({ device_code: 'device', user_code: 'ABCD1234', verification_url: 'https://trakt.tv/activate', interval: 1, expires_in: 600 });
    if (path === 'oauth/device/token') return reply({ access_token: 'access', refresh_token: 'refresh', created_at: Math.floor(Date.now() / 1000), expires_in: 86400 });
    if (request.method === 'POST') {
      told.push({ path, body: text });
      return reply({}, 201);
    }
    if (path === 'users/settings') return reply({ user: { username: 'sample' } });
    if (path === 'sync/last_activities') return reply({ movies: {}, episodes: { watched_at: '2026-01-01T10:00:00.000Z' }, shows: {} });
    if (path === 'sync/history/episodes' && url.searchParams.get('page') === '1') {
      return reply([{ id: 1, watched_at: '2026-01-01T10:00:00.000Z', episode: { season: 1, number: 3, ids: { tmdb: 113 } }, show: { title: 'Tide Pools', ids: { tmdb: 11 } } }]);
    }
    return reply([]);
  });
}).listen(9303);
