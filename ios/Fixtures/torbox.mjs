// A stand-in for TorBox, with made-up videos that all play the same sample. Used by the simulator tests.
import { createReadStream, statSync } from 'node:fs';
import http from 'node:http';

const PORT = 9300;
const KEY = 'sample-box-pass';
const sample = new URL('sample.mkv', import.meta.url);
const { size: sampleSize } = statSync(sample);

const file = (id, name, size) => ({ id, name, short_name: name.split('/').pop(), size, mimetype: '', infected: false, zipped: false });
const download = (id, name, day, files) => ({
  id,
  name,
  created_at: `2025-0${day}-10T10:00:00Z`,
  download_present: true,
  files: files.map(([path, size], index) => file(index, `${name}/${path}`, size)),
});
const parts = (count, size) => Array.from({ length: count }, (_, index) => [`Part ${index + 1}.mkv`, size]);

const lists = {
  torrents: [
    download(1, 'Drakensberg holiday', 1, [
      ['Part 1.mkv', 2.1e9], ['Part 2.mkv', 2.4e9], ['Part 2.en.srt', 9000], ['Part 3.mkv', 1.9e9], ['Hiking.to.the.falls.mkv', 8.6e8],
    ]),
    download(2, 'Christmas tapes', 2, parts(9, 1.2e9)),
    download(3, 'Family birthdays', 3, parts(12, 9e8)),
    download(4, 'Garden Route road trip', 4, parts(6, 3e9)),
  ],
  usenet: [download(5, 'School concerts', 5, parts(7, 7e8)), download(6, 'Weddings', 6, parts(3, 5e9))],
  webdl: [download(7, 'Grans.80th.birthday.1080p.mkv', 7, [['Grans.80th.birthday.1080p.mkv', 1.5e9]])],
};

let links = 0;
const refused = new Set();

const server = http.createServer((request, response) => {
  const url = new URL(request.url, 'http://localhost');
  const reply = (body, status = 200) => {
    response.writeHead(status, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(body));
  };
  const [, , , group, call] = url.pathname.split('/');

  if (url.pathname.startsWith('/file/')) {
    const [, , number, name] = url.pathname.split('/');
    // The first link to Weddings, part 3 is refused, as if it had expired.
    if (name === '6-2' && !refused.has(name)) refused.add(name).add(number);
    if (refused.has(number)) return reply({}, 403);
    if (name.endsWith('-srt')) return response.end('1\n00:00:00,000 --> 00:05:00,000\nA separate subtitle file\n');
    const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
    const from = range ? Number(range[1]) : 0;
    const to = range?.[2] ? Number(range[2]) : sampleSize - 1;
    response.writeHead(range ? 206 : 200, {
      'Content-Type': 'application/octet-stream',
      'Accept-Ranges': 'bytes',
      'Content-Length': to - from + 1,
      ...(range ? { 'Content-Range': `bytes ${from}-${to}/${sampleSize}` } : {}),
    });
    return createReadStream(sample, { start: from, end: to }).pipe(response);
  }

  const given = url.searchParams.get('token') ?? request.headers.authorization?.replace('Bearer ', '');
  if (given !== KEY) return reply({ success: false, error: 'BAD_TOKEN', detail: 'Bad token', data: null }, 403);
  if (group === 'user') return reply({ success: true, data: { id: 1 } });
  if (call === 'mylist') return reply({ success: true, data: lists[group] });
  if (call === 'requestdl') {
    const id = ['torrent_id', 'usenet_id', 'web_id'].map((name) => url.searchParams.get(name)).find(Boolean);
    const fileId = Number(url.searchParams.get('file_id'));
    const name = lists[group].find((item) => String(item.id) === id)?.files[fileId]?.name;
    if (!name) return reply({ success: false, error: 'ITEM_NOT_FOUND', detail: '', data: null });
    links += 1;
    return reply({ success: true, data: `http://localhost:${PORT}/file/${links}/${id}-${fileId}${name.endsWith('.srt') ? '-srt' : ''}` });
  }
  return reply({}, 404);
});

server.listen(PORT, () => console.log('Ready'));
