// The rules for finding the parts to skip. The iPad app has the same ones, tested in SkipTests.swift.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { build } from 'esbuild';

const load = async (path) => {
  const { outputFiles } = await build({ entryPoints: [path], bundle: true, format: 'esm', write: false, platform: 'node' });
  return import(`data:text/javascript;base64,${Buffer.from(outputFiles[0].contents).toString('base64')}`);
};
const { combine, fromChapters, readIntroDB, readSkipDB, Skips } = await load('service/src/skips.ts');
const { readChapters } = await load('service/src/mkv.ts');
const times = (parts) => parts.map(({ kind, start, end }) => `${kind} ${Math.floor(start)}-${Math.floor(end)}`);

test('the answers of SkipDB and IntroDB', () => {
  const skipDB = { segments: { intro: { start_ms: 229500, end_ms: 246500, match: 'exact' }, recap: null, outro: { start_ms: 2734000, end_ms: 2800000, match: 'shifted' }, preview: { start_ms: 1000, end_ms: 30000, match: 'out-of-range' } } };
  assert.deepEqual(times(readSkipDB(skipDB, 2800)), ['intro 229-246', 'credits 2734-2800']);
  const introDB = { intro: { start_ms: 60000, end_ms: 90000 }, recap: null, outro: { start_ms: 2700000, end_ms: 2790000 }, post_credits: null, no_intro: false };
  assert.deepEqual(times(readIntroDB(introDB, 2800)), ['intro 60-90', 'credits 2700-2790']);
  assert.deepEqual(times(readIntroDB(introDB, 2750)), ['intro 60-90'], 'credits that end after the video are for another cut');
  for (const odd of [undefined, null, [], 'no', { segments: 'odd', intro: 'odd' }]) assert.deepEqual([...readSkipDB(odd, 2800), ...readIntroDB(odd, 2800)], []);
});

test('the names of chapters', () => {
  const parts = (list, isEpisode = true) => times(fromChapters(list.map(([start, title]) => ({ start, title })), 2800, isEpisode));
  assert.deepEqual(parts([[0, 'Previously on Sea Life'], [60, '02. Opening Credits'], [150, 'Part 1'], [2700, 'End Credits']]), ['recap 0-60', 'intro 60-150', 'credits 2700-2800']);
  assert.deepEqual(parts([[0, 'Prologue'], [90, 'Intro Start'], [180, 'Intro End'], [2600, 'ED'], [2690, 'Next Time']]), ['intro 90-180', 'credits 2600-2690', 'preview 2690-2800']);
  assert.deepEqual(parts([[0, 'Chapter 1'], [600, 'Chapter 2'], [1200, 'Opening Night'], [1300, 'Ed Gein'], [1400, 'The Credits Roll']]), []);
  assert.deepEqual(parts([[0, 'Opening'], [400, 'Credits'], [500, '']]), [], 'too long for an intro, and too early for credits');
  assert.deepEqual(parts([[0, 'Opening'], [100, 'The Beach'], [2500, 'Ending'], [2600, 'Credits']], false), ['credits 2600-2800']);
});

test('each kind comes from the best source that has it', () => {
  const part = (kind, start, end) => ({ kind, start, end, isLast: false });
  const { parts, from } = combine([
    [part('credits', 2700, 2790)],
    [part('intro', 60, 120), part('credits', 2600, 2650)],
    // The same minute, called something else.
    [part('recap', 62, 118), part('intro', 0, 50)],
    [part('recap', 0, 55)],
  ]);
  assert.deepEqual(times(parts), ['recap 0-55', 'intro 60-120', 'credits 2700-2790']);
  assert.deepEqual(from, [3, 1, 0]);
});

test('the chapters of an MKV, before or after the video', async () => {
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
  const chapter = (start, title, hidden = 0) => element(0xb6, element(0x91, bytes(start * 1e9)), element(0x98, [hidden]), element(0x80, element(0x85, Buffer.from(title))));
  const chapters = element(0x1043a770,
    element(0x45b9, element(0x45dd, [1]), chapter(5, 'Ordered')),
    element(0x45b9, chapter(0, 'Other')),
    element(0x45b9, element(0x45db, [1]), chapter(0, 'Vor­spann é'), chapter(90.5, 'Intro'), chapter(100, 'Hidden', 1)));
  const wanted = [{ start: 0, title: 'Vor­spann é' }, { start: 90.5, title: 'Intro' }];
  const seek = (place) => element(0x114d9b74, element(0x4dbb, element(0x53ab, bytes(0x1043a770)), element(0x53ac, [place >>> 24, (place >> 16) & 255, (place >> 8) & 255, place & 255])));
  const cluster = element(0x1f43b675, Buffer.alloc(400000));
  const file = (...parts) => Buffer.concat([element(0x1a45dfa3, [0]), element(0x18538067, ...parts)]);
  const early = file(chapters, cluster);
  const late = file(seek(seek(0).length + cluster.length), cluster, chapters);
  const reads = (video) => {
    const asked = [];
    return { asked, read: async (from, length) => (asked.push(length), video.slice(from, from + length)) };
  };
  const [first, second] = [reads(early), reads(late)];
  assert.deepEqual(await readChapters(first.read), wanted);
  assert.equal(first.asked.length, 1);
  assert.deepEqual(await readChapters(second.read), wanted);
  assert.equal(second.asked.length, 3);
  assert.deepEqual(await readChapters(async () => Buffer.from('not a video')), []);
  for (let length = 0; length < 200; length += 7) assert.ok(Array.isArray(await readChapters(async (from) => early.slice(from, length))));
});

test('a source that fails or is slow does not hold back the others', { timeout: 14000 }, async () => {
  const skips = new Skips('http://localhost:1', 'http://localhost:1', 'http://localhost:1');
  const question = { file: 'torrent:1:1', item: { kind: 'show', number: 7, season: 1, episodes: [2] }, duration: 2800, imdb: async () => undefined, chapters: async () => [{ start: 90, title: 'Intro' }, { start: 150, title: 'Part 1' }] };
  assert.deepEqual(times(await skips.parts(question)), ['intro 90-150']);
  const start = Date.now();
  assert.deepEqual(times(await skips.parts({ ...question, imdb: () => new Promise((resolve) => setTimeout(resolve, 9000)) })), ['intro 90-150']);
  assert.ok(Date.now() - start < 7000);
});
