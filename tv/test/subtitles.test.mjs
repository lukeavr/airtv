// The rules for finding English subtitles and lining them up. The iPad app has the same ones, tested in SubtitleTests.swift.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { build } from 'esbuild';

const load = async (path) => {
  const { outputFiles } = await build({ entryPoints: [path], bundle: true, format: 'esm', write: false, platform: 'node' });
  return import(`data:text/javascript;base64,${Buffer.from(outputFiles[0].contents).toString('base64')}`);
};
const { align, candidates } = await load('service/src/subtitles.ts');
const { readTimes } = await load('service/src/mkv.ts');
const { moveSubtitle, readWebSubtitle, webSubtitle } = await load('../shared/subtitles.ts');

/** Lines with uneven gaps, as people speak. */
const film = [];
for (let time = 40, seed = 7; time < 5400; ) {
  film.push(time);
  seed = (seed * 16807) % 2147483647;
  time += 1.2 + ((seed % 1000) / 1000) * (seed % 11 === 0 ? 40 : 4);
}

test('the text of a subtitle found online', () => {
  const text = webSubtitle({ file: '1951976249', shift: -1.28, speed: 1.0427093 });
  assert.equal(text, 'web:1951976249:-1280:1.042709');
  assert.deepEqual(readWebSubtitle(text), { file: '1951976249', shift: -1.28, speed: 1.042709 });
  assert.equal(moveSubtitle(text, 0.25), 'web:1951976249:-1030:1.042709');
  assert.deepEqual(readWebSubtitle('web:5:0:1.0'), { file: '5', shift: 0, speed: 1 }, 'as the iPad writes it');
  for (const odd of ['off', 'web:auto', 'web:5/../6:0:1', 'web:5:0:0', 'srt:torrent:1:2']) assert.equal(readWebSubtitle(odd), undefined);
  assert.equal(moveSubtitle('text:0', 1), 'text:0');
});

test('the shift and the speed are found, and another title does not fit', () => {
  const other = film.filter((_, index) => index % 4);
  for (const speed of [1, 25 / (24000 / 1001)]) {
    const best = align(film, other.map((time) => (time - 7.3) / speed));
    assert.ok(best.score > 0.95 && Math.abs(best.shift - 7.3) < 0.05 && Math.abs(best.speed - speed) < 0.0001, JSON.stringify(best));
  }
  const wrong = film.map((time) => time * 1.31 + Math.sin(time) * 9).sort((a, b) => a - b);
  assert.ok(align(film, wrong).score < 0.3);
  assert.equal(align([], [1]).score, 0);
});

test('only English subtitles are kept, with the same release first', () => {
  const list = [
    { lang: 'fre', url: 'https://x/file/1' },
    { lang: 'eng', url: 'https://x/file/2', movieReleaseName: 'Film.2020.HDTV.x264-ABC' },
    { lang: 'eng', url: 'https://x/file/3', subtitleFileName: 'Film.2020.1080p.BluRay.x264-SAMPLE.srt' },
    { lang: 'eng', url: 'https://x/file/3' },
    { lang: 'eng', url: 'https://x/file/../4x' },
    { lang: 'eng' },
  ];
  assert.deepEqual(candidates({ subtitles: list }, 'Film.2020.2160p.BluRay.x265-SAMPLE.mkv').map(({ file }) => file), ['3', '2']);
  assert.deepEqual(candidates({}, ''), []);
});

test('the times of the subtitles in an MKV come from its index', async () => {
  const bytes = (value) => {
    const all = [];
    for (let rest = value; rest > 0 || !all.length; rest = Math.floor(rest / 256)) all.unshift(rest % 256);
    return all;
  };
  const element = (id, ...content) => {
    const body = Buffer.concat(content.map((part) => Buffer.from(part)));
    const size = Buffer.alloc(4);
    size.writeUInt32BE(0x10000000 + body.length);
    return Buffer.concat([Buffer.from(bytes(id)), size, body]);
  };
  const track = (number, type, language) => element(0xae, element(0xd7, bytes(number)), element(0x83, bytes(type)), element(0x22b59c, Buffer.from(language)));
  const tracks = element(0x1654ae6b, track(1, 1, 'und'), track(2, 0x11, 'fre'), track(3, 0x11, 'eng'));
  const info = element(0x1549a966, element(0x2ad7b1, bytes(1000000)));
  const cues = element(0x1c53bb6b, ...film.map((time) => element(0xbb, element(0xb3, bytes(Math.round(time * 1000))), element(0xb7, element(0xf7, [1])), element(0xb7, element(0xf7, [3])))));
  const seek = (place) => element(0x114d9b74, element(0x4dbb, element(0x53ab, bytes(0x1c53bb6b)), element(0x53ac, [place >>> 24, (place >> 16) & 255, (place >> 8) & 255, place & 255])));
  const cluster = element(0x1f43b675, Buffer.alloc(400000));
  const video = Buffer.concat([element(0x1a45dfa3, [0]), element(0x18538067, seek(seek(0).length + info.length + tracks.length + cluster.length), info, tracks, cluster, cues)]);
  let asked = 0;
  const times = await readTimes(async (from, length) => {
    const part = video.slice(from, from + length);
    asked += part.length;
    return part;
  });
  assert.equal(times.length, 1);
  assert.equal(times[0].length, film.length);
  assert.ok(times[0].every((time, index) => Math.abs(time - film[index]) < 0.0011));
  assert.ok(asked < video.length);
  assert.deepEqual(await readTimes(async () => Buffer.from('not a video')), []);
  for (const length of [0, 1, 5, 20, 40, 60, 90, 130]) assert.deepEqual(await readTimes(async (from) => video.slice(from, length)), []);
});
