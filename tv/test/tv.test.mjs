import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { after, before, test } from 'node:test';
import { build } from 'esbuild';
import { badLink, link, Remote, SimulatedTV, sleep, startMovieDatabase, startSkips, startStremio, startSubtitles, startTorBox, startTrakt, startTwitch, until, video } from './helpers/tv.mjs';

const tv = new SimulatedTV();
const ipad = new Remote();
const iphone = new Remote('iphone', 'Sample iPhone');
let box;
let movies;
let trakt;
let skips;
let addon;
let slowAddon;
let subtitles;
let twitch;

before(async () => {
  box = startTorBox();
  movies = startMovieDatabase();
  trakt = startTrakt();
  skips = startSkips();
  addon = startStremio();
  slowAddon = startStremio(9208, 'Slow Addon');
  subtitles = startSubtitles();
  twitch = startTwitch();
  await tv.startService();
  await tv.openApp();
  await until('the first screen', async () => (await tv.text()).includes('Living room TV'));
});

after(async () => {
  await tv.stop();
  box.server.closeAllConnections();
  box.server.close();
  movies.server.closeAllConnections();
  movies.server.close();
  trakt.server.closeAllConnections();
  trakt.server.close();
  skips.server.closeAllConnections();
  skips.server.close();
  addon.server.closeAllConnections();
  addon.server.close();
  slowAddon.server.closeAllConnections();
  slowAddon.server.close();
  subtitles.server.closeAllConnections();
  subtitles.server.close();
  twitch.server.closeAllConnections();
  twitch.server.close();
});

const playing = (body) => body.status === 'playing';

test('strangers and wrong versions are refused', async () => {
  for (const [type, v, code] of [['control', 1, 'notPaired'], ['hello', 1, 'notPaired'], ['hello', 2, 'version']]) {
    const stranger = new Remote('stranger');
    await stranger.connect();
    const reply = await stranger.reply(type, { deviceId: 'stranger', secret: 'x' }, v);
    assert.equal(reply.body.code, code);
    await until('the connection to close', () => stranger.closed);
  }
});

test('five wrong codes cancel pairing', async () => {
  const guesser = new Remote('guesser');
  await guesser.connect();
  guesser.send('pair.start', { deviceId: 'guesser', deviceName: 'Guesser' });
  await until('the code', async () => (await tv.text()).includes('Enter this code'));
  const codes = [];
  for (let i = 0; i < 5; i += 1) codes.push((await guesser.reply('pair.code', { code: 'nope' })).body.code);
  assert.deepEqual(codes, ['wrongCode', 'wrongCode', 'wrongCode', 'wrongCode', 'codeExpired']);
  await until('the code to go away', async () => (await tv.text()).includes('Ready to play'));
  guesser.close();
});

test('pairing works, and the database holds no plain secret', async () => {
  await ipad.connect();
  const reply = await ipad.pair(tv);
  assert.equal(reply.type, 'pair.done');
  assert.equal(reply.body.tvName, 'Living room TV');
  ipad.send('key.set', { torboxKey: 'sample-box-pass' });
  const { body } = await ipad.hello();
  assert.equal(body.appOpen, true);
  assert.equal(body.storage, 'database');
  await until('the key to be saved', async () => (await ipad.hello()).body.hasKey);
  assert.ok(!readFileSync(tv.database, 'utf8').includes(ipad.secret));
});

test('the TV takes over the newest accent and wallpaper', async () => {
  assert.equal((await ipad.hello()).body.look, 0);
  const accent = () => tv.page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--accent').trim());
  const look = { accent: '#33AAFF', onAccent: '#1D1400', picture: Buffer.from('picture').toString('base64'), art: true, changed: 2000 };
  ipad.send('look.set', look);
  await until('the accent', async () => (await accent()) === '#33AAFF');
  assert.ok(await tv.page.evaluate(() => document.documentElement.classList.contains('frosted')));
  // An older look, and one that is not a colour or a picture, change nothing.
  ipad.send('look.set', { ...look, accent: '#000000', changed: 1000 });
  ipad.send('look.set', { ...look, accent: 'red; }', changed: 3000 });
  assert.equal((await ipad.hello()).body.look, 2000);
  assert.equal(await accent(), '#33AAFF');
  ipad.send('look.set', { ...look, accent: '#FFB020', picture: '");}', changed: 4000 });
  await until('the plain background', () => tv.page.evaluate(() => !document.documentElement.classList.contains('frosted')));
  assert.equal(await accent(), '#FFB020');
});

test('a handoff waits for the iPad, then starts at the same place', async () => {
  const playAt = Date.now() + 4000;
  ipad.send('handoff', video({ playAt }));
  const started = await ipad.next('started');
  const late = Date.now() - playAt;
  // Chrome starts at once, so it is early by the time a real TV needs.
  assert.ok(late > -400 && late < 400, `started ${late} ms after the moment asked for`);
  assert.ok(Math.abs(started.position - 100) < 1.5, `started at ${started.position}`);
  assert.ok(started.loadTime > 0 && started.loadTime < 10, `load time ${started.loadTime}`);
  assert.equal(await tv.page.evaluate(() => window.lastStart), 100);
  const state = await ipad.next('state', (body) => playing(body) && body.position > 101);
  assert.equal(state.title, 'Sample holiday');
});

test('the iPad can control the TV', async () => {
  ipad.send('control', { action: 'pause' });
  await ipad.next('state', (body) => body.status === 'paused');
  ipad.send('control', { action: 'seek', value: 200 });
  await ipad.next('state', (body) => Math.abs(body.position - 200) < 1);
  ipad.send('control', { action: 'play' });
  await ipad.next('state', (body) => playing(body) && body.position > 200.5);
  tv.luna.length = 0;
  ipad.send('control', { action: 'subtitle', value: 'text:0' });
  await ipad.next('state', (body) => body.subtitle === 'text:0');
  await until('the subtitle calls', () => tv.luna.length === 2);
  assert.deepEqual(tv.luna, [
    ['setSubtitleEnable', { mediaId: 'media1', enable: true }],
    ['selectTrack', { mediaId: 'media1', type: 'text', index: 0 }],
  ]);
  ipad.send('control', { action: 'audio', value: 1 });
  await ipad.next('state', (body) => body.audio === 1);
  await until('the audio call', () => tv.luna.some(([, params]) => params.type === 'audio' && params.index === 1));
});

test('separate subtitle files are shown, in either text encoding', async () => {
  ipad.send('control', { action: 'subtitle', value: 'srt:torrent:1:99' });
  await until('the words', () => tv.page.evaluate(() => document.getElementById('cue').textContent === 'Café on the beach'));
  ipad.send('control', { action: 'subtitle', value: 'off' });
  await until('the words to go', () => tv.page.evaluate(() => document.getElementById('cue').textContent === ''));
});

test('the TV remote skips, pauses and opens menus', async () => {
  await tv.key('Escape'); // Hides the panel.
  const before = (await tv.video()).time;
  await tv.page.keyboard.down('ArrowRight');
  await tv.page.keyboard.down('ArrowRight');
  assert.ok((await tv.video()).time - before < 5, 'does not move while the button is held');
  await tv.page.keyboard.up('ArrowRight');
  await until('the skip', async () => (await tv.video()).time - before > 19);
  await tv.key('Escape');
  await tv.key('Enter');
  await until('a pause', async () => (await tv.video()).paused);
  await tv.key('ArrowUp');
  await tv.key('Escape');
  await tv.key('ArrowUp');
  await tv.key('Enter');
  await until('the audio menu', async () => (await tv.text()).includes('Afrikaans, AC-3'));
  await tv.key('ArrowUp');
  await tv.key('Enter');
  await ipad.next('state', (body) => body.audio === 0);
  await tv.tvKey(415);
  await until('playing', async () => !(await tv.video()).paused);
});

test('Back stops the video and keeps its place, and a card starts it again', async () => {
  const { time } = await tv.video();
  await tv.tvKey(461);
  await tv.tvKey(461);
  await until('the card', async () => (await tv.text()).includes('Continue Watching'));
  assert.equal((await tv.video()).count, 0);
  const saved = await ipad.next('positions', ({ records }) => records.some((record) => record.position >= time - 1));
  assert.equal(saved.records[0].watched, false);
  await ipad.next('state', (body) => body.status === 'idle');
  await tv.key('Enter');
  const state = await ipad.next('state', playing);
  assert.ok(Math.abs(state.position - time) < 5, `${state.position} is close to ${time}`);
  assert.ok(box.asked.at(-1).includes('torrent_id=1&file_id=2'));
  assert.equal(state.tracks.audio.length, 2);
});

test('a refused link is replaced once', async () => {
  box.refused.add('stale');
  ipad.received.length = 0;
  ipad.send('handoff', video({ link: link('stale'), position: 50 }));
  // The video from the test before can still report its own start, from another place.
  await ipad.next('started', ({ position }) => Math.abs(position - 50) < 1.5);
});

test('a file that cannot be played is reported, and the reason shown', async () => {
  ipad.send('handoff', video({ file: 'torrent:1:7', link: badLink }));
  assert.deepEqual(await ipad.next('failed'), { file: 'torrent:1:7', reason: 'format' });
  await until('the message', async () => (await tv.text()).includes('could not play this video'));
  box.refused.add('gone');
  ipad.send('handoff', video({ file: 'torrent:404:1', link: link('gone') }));
  assert.equal((await ipad.next('failed')).reason, 'gone');
  await until('the message', async () => (await tv.text()).includes('no longer in TorBox'));
});

test('Play next appears at the end', async () => {
  ipad.send('handoff', video({ position: 296 }));
  const { records } = await ipad.next('positions', (body) => body.records[0].watched, 20000);
  await ipad.next('state', (body) => body.status === 'ended');
  await until('Play next', async () => (await tv.text()).includes('part 2'));
  assert.equal(records[0].file, 'torrent:1:2');
  await tv.key('Enter');
  const state = await ipad.next('state', playing);
  assert.equal(state.file, 'torrent:1:3');
  assert.equal(state.title, 'Sample holiday, part 2');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
});

test('a watched video counts as started again after a minute', async () => {
  const { outputFiles } = await build({ entryPoints: ['service/src/positions.ts'], bundle: true, format: 'esm', write: false });
  const { Viewing } = await import(`data:text/javascript,${encodeURIComponent(outputFiles[0].text)}`);
  const viewing = new Viewing(true);
  for (let place = 0; place <= 800; place += 10) viewing.moved(place, 1000);
  assert.ok(viewing.keepsRecord(800, 1000), 'skips do not count');
  for (let place = 300; place <= 360; place += 1) viewing.moved(place, 1000);
  assert.ok(viewing.watched && viewing.keepsRecord(360, 1000));
  viewing.moved(361, 1000);
  assert.ok(!viewing.watched && !viewing.keepsRecord(361, 1000));
  viewing.moved(900, 1000);
  assert.ok(viewing.watched && !viewing.keepsRecord(900, 1000));
});

test('positions are shared between devices, and the newest wins', async () => {
  await iphone.connect();
  await iphone.pair(tv);
  // This phone's clock is an hour slow.
  const slow = Date.now() - 3600000;
  await iphone.hello({ time: slow });
  const all = await iphone.next('positions');
  assert.ok(all.records.some((record) => record.file === 'torrent:1:2'));
  ipad.received.length = 0;
  const record = { file: 'usenet:5:6', title: 'From the phone', folder: '', position: 70, duration: 900, watched: false, device: 'Sample iPhone' };
  iphone.send('positions', { records: [{ ...record, changed: slow }] });
  const { records } = await ipad.next('positions');
  assert.equal(records[0].position, 70);
  assert.ok(Math.abs(records[0].changed - Date.now()) < 3000, 'the clocks are matched');
  iphone.send('positions', { records: [{ ...record, position: 5, changed: slow - 60000 }] });
  await until('the card', async () => (await tv.text()).includes('From the phone'));
  await sleep(200);
  const again = await iphone.hello({ time: slow });
  assert.equal(again.type, 'welcome');
  const latest = await iphone.next('positions', (body) => body.records.some((row) => row.file === 'usenet:5:6'));
  assert.equal(latest.records.find((row) => row.file === 'usenet:5:6').position, 70);
  iphone.close();
});

const episode = (file, season, number, extra = {}) => ({
  file, title: `Sea Life S${season} E${number}`, name: `Sea.Life.S0${season}E0${number}.mkv`, detail: '1080p, 2 GB', folder: `torrent:7/${season}`, season, episodes: [number], ...extra,
});

test('the library arrives in parts, and playing a show starts where it was left', async () => {
  assert.equal((await ipad.hello()).body.library, '');
  const show = {
    id: 'show:7', kind: 'show', name: 'Sea Life', year: 2020, genres: ['Animation'], overview: 'Fish.', rating: 7.5, poster: '/p.jpg', added: 2, language: 'en', themes: ['ocean'],
    files: [episode('torrent:7:1', 1, 1), episode('torrent:7:2', 1, 2), episode('torrent:7:4', 2, 1, { detail: '4K, 9 GB' }), episode('torrent:8:4', 2, 1)],
  };
  const others = Array.from({ length: 70 }, (_, index) => ({
    id: `movie:${index}`, kind: 'movie', name: `Movie ${index}`, added: 1, year: 1970 + (index % 20), genres: index < 3 ? ['Drama'] : undefined, themes: index < 2 ? ['ocean'] : [],
    files: [{ file: `usenet:9:${index}`, title: `Movie ${index}`, name: 'a.mkv', detail: '1 GB', folder: `usenet:9:${index}` }],
  }));
  const send = (part, titles) => ipad.send('library', { version: 'one', part, parts: 2, movieKey: 'sample-movie-pass', titles });
  send(0, [show]);
  send(1, others);
  // The local library is shown first. It is empty, and the tests of the TorBox library follow.
  await until('the empty local library', async () => (await tv.text()).includes('Your local library is empty'));
  assert.ok(!(await tv.text()).includes('View all 70'));
  await tv.page.evaluate(() => document.querySelector('[data-id="settings"]').click());
  await tv.page.evaluate(() => document.querySelector('[data-id="source"]').click());
  await until('the choice', async () => (await tv.text()).includes('✓ Local library'));
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === 'TorBox library').click());
  await until('the setting', async () => (await tv.text()).includes('Shows the TorBox library'));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('View all 70'));
  const now = Date.now();
  ipad.send('positions', {
    records: [
      { file: 'torrent:7:2', title: '', folder: '', position: 0, duration: 300, watched: true, changed: now, device: '' },
      { file: 'torrent:8:4', title: 'Sea Life S2 E1', folder: '', position: 120, duration: 300, watched: false, changed: now - 1, device: '' },
    ],
  });
  await until('the show in Continue Watching', () => tv.page.evaluate(() => document.querySelector('[data-id="continue:torrent:8:4"]')));
  await tv.page.evaluate(() => document.querySelector('[data-id="show:show:7"]').focus());
  await tv.key('Enter');
  // The first season was watched to its end last, so the show carries on with the next one.
  await until('the page of the show', async () => /Resume S2 E1/.test(await tv.text()));
  await until('the details', async () => /High tide/.test(await tv.text()) && /TV-G/.test(await tv.text()) && /With Sample Actor/.test(await tv.text()));
  await tv.key('ArrowDown');
  await tv.key('ArrowDown');
  assert.equal(await tv.page.evaluate(() => document.activeElement.dataset.id), 'episode:2:1');
  await tv.key('ArrowUp');
  assert.equal(await tv.page.evaluate(() => document.activeElement.dataset.id), 'season:2');
  await tv.key('ArrowUp');

  // Holding OK opens the menu, and TorBox lists the files. The one watched last has the tick.
  await tv.page.keyboard.down('Enter');
  await tv.page.keyboard.down('Enter');
  await until('the menu', () => tv.page.evaluate(() => document.querySelector('.choice')));
  await tv.page.keyboard.up('Enter');
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === 'TorBox').click());
  await until('the files', async () => (await tv.text()).includes('Files for Sea Life, S2 E1'));
  assert.match(await tv.text(), /✓ 1080p, 2 GB/);
  assert.equal((await tv.video()).count, 0);
  ipad.received.length = 0;
  await tv.key('Enter');
  const state = await ipad.next('state', playing);
  assert.equal(state.file, 'torrent:7:4', 'the largest file comes first in the list');
  assert.ok(Math.abs(state.position - 110) < 5, 'another file carries on from the same place, a little earlier');

  // Back closes the panel, then returns to the show.
  await tv.tvKey(461);
  await tv.tvKey(461);
  await until('the page of the show', async () => (await tv.text()).includes('High tide'));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  assert.equal(await tv.page.evaluate(() => document.activeElement.dataset.id), 'show:show:7');
});

test('the next episode after a play added elsewhere shows in Continue Watching', async () => {
  // A "next" record: the episode after a play added on another device, not watched here yet.
  const now = Date.now() + 100000;
  ipad.send('positions', {
    records: [{ file: 'torrent:7:2', title: 'Sea Life S1 E2', folder: 'Sea Life', position: 0, duration: 0, watched: false, next: true, changed: now, device: 'Trakt' }],
  });
  await until('the next episode card', () => tv.page.evaluate(() => document.querySelector('[data-id="continue:torrent:7:2"]')));
  const card = await tv.page.evaluate(() => document.querySelector('[data-id="continue:torrent:7:2"]').textContent);
  assert.match(card, /Next episode/);
  // It hides once the episode is watched.
  ipad.send('positions', {
    records: [{ file: 'torrent:7:2', title: 'Sea Life S1 E2', folder: 'Sea Life', position: 400, duration: 600, watched: true, changed: now + 1000, device: '' }],
  });
  await until('the card to go', () => tv.page.evaluate(() => !document.querySelector('[data-id="continue:torrent:7:2"]')));
});

test('the next episodes come from Up Next, also while rewatching', async () => {
  const card = (id) => tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`)?.textContent, id);
  const time = Date.now() + 200000;
  // Watched long ago, so AirTV's own rule would never offer it.
  ipad.received.length = 0;
  ipad.send('upnext', {
    read: Date.now() - 1000,
    hidden: {},
    episodes: [{ show: 7, name: 'Sea Life', season: 1, episode: 2, time }, { show: 9, name: 'Sea Shore', season: 1, episode: 2, time: time - 1 }, { show: 'bad' }],
  });
  await until('the next episode in the library', () => card('next:7'));
  assert.match(await card('next:7'), /S1 E2, Next episode$/);
  assert.match(await card('next:9'), /Sea Shore.*not in TorBox/);
  // An older reading changes nothing.
  ipad.send('upnext', { read: 5, hidden: {}, episodes: [] });
  // It plays from the start, because it was watched before.
  await tv.page.evaluate(() => document.querySelector('[data-id="next:7"]').click());
  const state = await ipad.next('state', (body) => body.status === 'playing', 15000);
  assert.equal(state.file, 'torrent:7:2');
  assert.ok(state.position < 10, 'from the start');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await until('the library', () => card('next:9'));

  // Finished here, so Trakt's answer is old.
  ipad.send('positions', {
    records: [{ file: 'torrent:7:2', title: 'Sea Life S1 E2', folder: 'Sea Life', position: 0, duration: 600, watched: true, changed: Date.now(), device: '' }],
  });
  ipad.send('upnext', { read: Date.now() - 500, hidden: {}, episodes: [{ show: 7, name: 'Sea Life', season: 1, episode: 2, time: Date.now() - 60000 }, { show: 9, name: 'Sea Shore', season: 1, episode: 2, time: time - 1 }] });
  await until('the old answer to go', async () => !(await card('next:7')));

  // Removing one tells every device, and a later play brings it back.
  await tv.page.evaluate(() => document.querySelector('[data-id="next:9"]').dispatchEvent(new CustomEvent('hold')));
  await until('its menu', async () => (await tv.text()).includes('Remove from Continue Watching'));
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent.includes('Remove from')).click());
  const told = await ipad.next('upnext', (body) => body.hidden[9]);
  assert.equal(told.hidden[9], time - 1);
  await until('the card to go', async () => !(await card('next:9')));
  ipad.send('upnext', { read: Date.now(), hidden: {}, episodes: [{ show: 9, name: 'Sea Shore', season: 1, episode: 2, time }] });
  await until('the card to return', () => card('next:9'));
  // Not out yet: the date takes the place of the usual text, and choosing it opens the show.
  const release = Date.now() + 40 * 86400000;
  await sleep(5);
  ipad.send('upnext', { read: Date.now(), hidden: {}, episodes: [
    { show: 9, name: 'Sea Shore', season: 1, episode: 2, time, release: { time: release } },
    { show: 10, name: 'Sea Wall', season: 2, episode: 1, time, release: { day: '2999-01-05' } },
    { show: 11, name: 'Sea Salt', season: 2, episode: 1, time, release: {} },
    { show: 12, name: 'Sea Bird', season: 2, episode: 1, time, release: { time: Date.now() - 1000 } },
  ] });
  const shown = await tv.page.evaluate((time) => {
    const date = new Date(time);
    const two = (value) => `${value}`.padStart(2, '0');
    return `S1 E2, Releasing on ${date.getFullYear()}/${two(date.getMonth() + 1)}/${two(date.getDate())} at ${two(date.getHours())}:${two(date.getMinutes())}`;
  }, release);
  await until('the release date', async () => (await card('next:9'))?.endsWith(shown));
  assert.match(await card('next:10'), /S2 E1, Releasing on 2999\/01\/05$/);
  assert.match(await card('next:11'), /S2 E1, Release date not known$/);
  assert.match(await card('next:12'), /S2 E1, Next episode, not in TorBox$/);
  if (process.env.SHOT) await tv.page.screenshot({ path: process.env.SHOT });
  // Signing out of Trakt forgets the list.
  await sleep(5);
  ipad.send('upnext', { read: Date.now(), hidden: {} });
  await until('no next episodes', async () => !(await card('next:9')));
});

test('holding OK marks episodes, seasons and shows as watched', async () => {
  const hold = async (id) => {
    await tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).focus(), id);
    await tv.page.keyboard.down('Enter');
    await tv.page.keyboard.down('Enter');
    await until('the menu', () => tv.page.evaluate(() => document.querySelector('.choice')));
    await tv.page.keyboard.up('Enter');
    return tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button'), (node) => node.textContent));
  };
  const press = (name) => tv.page.evaluate((name) => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === name).click(), name);

  assert.ok((await hold('show:show:7')).includes('Mark show as watched'));
  await tv.tvKey(461);
  await tv.key('Enter');
  await until('the page of the show', async () => (await tv.text()).includes('High tide'));
  assert.deepEqual(await hold('episode:2:1'), [
    'Add to Library', 'TorBox', 'Play from the beginning', 'Mark as watched', 'Mark as unwatched', 'Mark all up to here as watched', 'Remove from Continue Watching',
  ]);
  ipad.received.length = 0;
  await press('Mark all up to here as watched');
  const { records } = await ipad.next('positions');
  assert.deepEqual(records.map(({ file, watched }) => [file, watched]), [['torrent:7:1', true], ['link:15:100003', true], ['torrent:7:4', true]], 'also the episode that is not in TorBox');
  await until('the mark', () => tv.page.evaluate(() => !!document.querySelector('[data-id="episode:2:1"] .watched')));

  const season = await hold('season:2');
  assert.deepEqual(season, ['Mark season 2 as watched', 'Mark season 2 as unwatched', 'Mark all up to here as watched'], 'its second episode is not in TorBox');
  await press(season[1]);
  await until('the mark to go', () => tv.page.evaluate(() => !document.querySelector('[data-id="episode:2:1"] .watched')));
  await hold('season:1');
  await press('Mark season 1 as unwatched');
  // The first episode that was marked is where the show carries on.
  await until('the first episode', async () => /Play S1 E1/.test(await tv.text()));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('a normal press plays, also on remotes that do not report letting go', async () => {
  await tv.key('Enter');
  await until('the page of the show', async () => /Play S1 E1/.test(await tv.text()));
  ipad.received.length = 0;
  await tv.page.keyboard.down('Enter');
  await ipad.next('state', playing);
  await tv.page.keyboard.up('Enter');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await tv.key('Escape');
});

test('YouTube opens in its own app', async () => {
  const shows = () => tv.page.evaluate(() => !!document.querySelector('[data-id="youtube"]'));
  // Off until a device switches it on.
  assert.equal(await shows(), false);
  ipad.send('online.set', { youTube: true, changed: 2000 });
  await until('the button', shows);
  tv.luna.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="youtube"]').click());
  await until('the call', () => tv.luna.length === 1);
  assert.deepEqual(tv.luna, [['launch', { id: 'youtube.leanback.v4' }]]);
  // An older choice of another device, and one that is not a choice, change nothing.
  ipad.send('online.set', { youTube: false, changed: 1000 });
  ipad.send('online.set', { youTube: 'no', changed: 3000 });
  await ipad.hello();
  assert.equal(await shows(), true);
  ipad.send('online.set', { youTube: false, changed: 4000 });
  await until('no button', async () => !(await shows()));
});

test('the first page has one row of buttons, and More has the rest', async () => {
  const row = () => tv.page.evaluate(() => Array.from(document.querySelectorAll('.options button'), (node) => node.textContent));
  assert.deepEqual(await row(), ['Search', 'Explore', 'Settings', 'More', 'Refresh']);
  // The choice that is known already gets what an older app left out.
  ipad.send('online.set', { youTube: false, twitch: true, changed: 4000 });
  await until('Twitch', async () => (await row()).includes('Twitch'));
  ipad.send('online.set', { youTube: true, twitch: true, changed: 4100 });
  await until('YouTube', async () => (await row()).includes('YouTube'));
  assert.deepEqual(await row(), ['Search', 'Explore', 'YouTube', 'Twitch', 'Settings', 'More', 'Refresh']);
  const fits = await tv.page.evaluate(() => { const all = Array.from(document.querySelectorAll('.options button'), (node) => node.getBoundingClientRect()); return all.every(({ top, right }) => top === all[0].top && right <= 1812); });
  assert.ok(fits, 'all of them are on the screen');
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/home.png` });
  await tv.page.evaluate(() => { document.querySelector('[data-id="more"]').focus(); document.activeElement.click(); });
  assert.deepEqual(await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button'), (node) => node.textContent)), ['All titles', 'Recently added', 'TV shows', 'Movies']);
  await tv.key('Enter');
  await until('all titles', async () => (await tv.text()).includes('All titles'));
  await tv.key('Escape');
  assert.equal(await tv.page.evaluate(() => document.activeElement.dataset.id), 'more');
});

test('a live channel can be chosen on the TV', async () => {
  const press = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  await press('twitch');
  await tv.page.evaluate(() => document.querySelector('[data-id="channel"]').focus());
  await tv.page.keyboard.type('not a channel');
  await tv.key('Enter');
  await tv.key('Enter');
  await until('the note', async () => (await tv.text()).includes('That is not the name of a channel.'));
  await tv.page.evaluate(() => { document.querySelector('[data-id="channel"]').value = ''; document.querySelector('[data-id="channel"]').focus(); });
  await tv.page.keyboard.type('https://www.twitch.tv/Sample_Channel?x=1');
  await tv.key('Enter');
  ipad.received.length = 0;
  await tv.key('Enter');
  await ipad.next('state', (body) => playing(body) && body.file === 'twitch:sample_channel');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  // It is offered again. One that is not live says so, and is not remembered.
  await until('the channel', () => tv.page.evaluate(() => !!document.querySelector('[data-id="channel:sample_channel"]')));
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/twitch.png` });
  await tv.page.evaluate(() => { document.querySelector('[data-id="channel"]').value = 'nobody'; });
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/twitch.png` });
  await press('watch');
  await until('the message', async () => (await tv.text()).includes('This channel is not live.'));
  await tv.key('Escape');
  await until('the page', () => tv.page.evaluate(() => !!document.querySelector('[data-id="watch"]')));
  assert.equal(await tv.page.evaluate(() => document.querySelectorAll('[data-id^="channel:"]').length), 1);
  await tv.key('Escape');

  // The button can open an app instead: a known one, or one whose ID is typed.
  await press('settings');
  await press('twitchsettings');
  await until('the settings', async () => (await tv.text()).includes('First add your Twitch Client ID'));
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/twitchsettings.png` });
  await press('twitchapp');
  assert.deepEqual(await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button'), (node) => node.textContent)), ['✓ Twitch', 'Twitch Lite', 'Twitch AdFree']);
  await tv.key('ArrowDown');
  await tv.key('Enter');
  await until('the other app', async () => (await tv.text()).includes('Twitch Lite') && (await tv.text()).includes('Opens the Twitch app'));
  const type = (text) => tv.page.evaluate((value) => { const field = document.querySelector('[data-id="appid"]'); field.value = value; field.dispatchEvent(new Event('input')); }, text);
  // The page has been drawn again by then.
  await sleep(500);
  await type('no id');
  await press('useapp');
  await until('the note', async () => (await tv.text()).includes('That is not an app id.'));
  await type('my.own.twitch');
  await press('useapp');
  await until('the typed app', async () => (await tv.text()).includes('my.own.twitch'));
  await tv.key('Escape');
  await tv.key('Escape');
  tv.luna.length = 0;
  await press('twitch');
  await until('the call', () => tv.luna.length === 1);
  assert.deepEqual(tv.luna, [['launch', { id: 'my.own.twitch' }]]);

  // Signing in on the TV, with the number that a device gives.
  ipad.send('online.set', { youTube: false, twitch: true, twitchClient: 'sampleclient', changed: 4150 });
  await press('settings');
  await press('twitchsettings');
  await until('the sign-in', async () => (await tv.text()).includes('Sign in to see the live channels you follow'));
  await press('twitchaccount');
  await until('the code', async () => (await tv.text()).includes('ABCDEFGH'));
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/signin.png` });
  await sleep(1500);
  twitch.entered = true;
  await until('the account', async () => (await tv.text()).includes('Signed in as sample_viewer'));
  await tv.call('chooseTwitch', { opens: 'live' });
  await tv.key('Escape');
  await tv.key('Escape');
  await press('twitch');
  const live = '[data-id="live:sample_channel"]';
  await until('the live channel', () => tv.page.evaluate((name) => !!document.querySelector(name), live));
  assert.equal(await tv.page.evaluate(() => document.querySelectorAll('[data-id^="live:"]').length), 1);
  assert.match(await tv.page.evaluate((name) => document.querySelector(name).textContent, live), /Sample_Channel.*Chess.*12K watching.*A long game/);
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/live.png` });
  // An old sign-in is renewed once, also when it is asked for twice at the same time.
  twitch.tokens[0] = 'tw-newer';
  const both = await Promise.all([tv.call('twitchLive'), tv.call('twitchLive')]);
  assert.ok(both.every(({ live: found }) => found.length === 1));
  assert.equal(twitch.spent.length, 1);
  // Another device without the number does not take it away, and nothing about the account reaches a device.
  ipad.send('online.set', { youTube: false, twitch: true, changed: 4160 });
  assert.ok(!/tw-access|tw-refresh|sample_viewer/.test(JSON.stringify(ipad.received)));
  await tv.call('twitchSignOut');
  await until('the sign-out', async () => (await tv.text()).includes('Sign in to see which channels'));
  await until('Twitch to hear of it', () => twitch.revoked.length === 1);
  await until('the sign-in to be deleted', () => !readFileSync(tv.database, 'utf8').includes('tw-refresh'));
  await tv.key('Escape');
  ipad.send('online.set', { youTube: false, twitch: false, changed: 4200 });
  await until('no Twitch', () => tv.page.evaluate(() => !document.querySelector('[data-id="twitch"]')));
});

test('Explore shows lists, more titles on the way down, and genres', async () => {
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  const open = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  await open('explore');
  await until('a list', async () => (await tv.text()).includes('Popular 100'));
  await until('a list that failed', async () => (await tv.text()).includes('The Movie Database is not responding.'));
  await until('titles like the one watched last', async () => /Because you watched Sea Life/.test(await tv.text()) && /Similar 100/.test(await tv.text()));
  assert.ok(movies.asked.some((path) => /discover.movie.*with_release_type=4%7C5&region=US&release_date.gte=\d{4}-\d\d-\d\d/.test(path)));
  await open('browse:movie');
  await until('the titles', async () => /Old 100/.test(await tv.text()));
  const choose = async (filter, name) => {
    await tv.page.evaluate((filter) => document.querySelector(`[data-id="filter:${filter}"]`).focus(), filter);
    await tv.key('Enter');
    await tv.page.evaluate((name) => [...document.querySelectorAll('.choice button')].find((node) => node.textContent === name).click(), name);
  };
  await choose('decade', '1970s');
  await choose('genre', 'Drama');
  await until('the chosen genre', () => movies.asked.some((path) => /discover.*with_genres=18.*gte=1970-01-01/.test(path)));
  assert.equal(await tv.page.evaluate(() => [...document.querySelectorAll('.chosen')].map((node) => node.textContent).join()), 'Drama,1970s');
  await choose('theme', 'Time travel');
  await until('the chosen theme', () => movies.asked.some((path) => /discover.*with_keywords=4379/.test(path)));
  await choose('theme', 'All themes');
  for (let press = 0; press < 12; press += 1) {
    await tv.key('ArrowDown');
    await sleep(60);
  }
  await until('the last page', async () => (await tv.text()).includes('Old 319'));
  await tv.page.evaluate(() => document.querySelector('[data-id="browse-movie:movie:201"]').focus());
  await tv.key('Enter');
  await until('the page of a movie', async () => (await tv.text()).includes('Not in TorBox'));
  // The first button is Add to Library, so Back on the remote leaves the page.
  await tv.key('Escape');
  await until('the list again', async () => (await focused()) === 'browse-movie:movie:201');
  await tv.key('Escape');
  await open('library');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('Providers lists what a service has, by TV shows and movies', async () => {
  const open = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  const pick = (name) => tv.page.evaluate((name) => [...document.querySelectorAll('.choice button')].find((node) => node.textContent.replace('✓ ', '') === name).click(), name);
  const chosen = () => tv.page.evaluate(() => [...document.querySelectorAll('.chosen')].map((node) => node.textContent).join());
  const asks = (what, pattern) => until(what, () => movies.asked.some((path) => pattern.test(decodeURIComponent(path))));
  await open('explore');
  await open('providers');
  await pick('BBC');
  await asks('shows of the BBC', /discover\/tv.*with_networks=4\|332\|3\|100\|1155/);
  await until('its page', async () => /BBC/.test(await tv.text()) && /Shows first released by BBC/.test(await tv.text()));
  await until('a show', async () => /Channel 100/.test(await tv.text()));
  await open('kind:movie');
  await asks('movies of BBC Film', /discover\/movie.*with_companies=288/);
  assert.equal(await chosen(), 'Movies');
  await until('the genres', () => tv.page.evaluate(() => !!document.querySelector('[data-id="filter:genre"]')));
  await open('provider');
  await pick('Netflix');
  await asks('movies on Netflix', /discover\/movie.*with_watch_providers=8&watch_region=ZA/);
  assert.match(await tv.text(), /Movies on Netflix in South Africa, from JustWatch/);
  // A filter works on top, and clearing it keeps the provider.
  await open('filter:decade');
  await pick('1970s');
  await asks('the decade as well', /gte=1970-01-01.*with_watch_providers=8/);
  await open('filter:clear');
  assert.match(await tv.text(), /Movies on Netflix/);
  // Showmax has only shows.
  await open('provider');
  await pick('Showmax');
  await asks('shows of Showmax', /discover\/tv.*with_networks=2265/);
  assert.equal(await tv.page.evaluate(() => !!document.querySelector('[data-id="kind:movie"]')), false);
  await tv.key('Escape');
  await until('Explore', async () => (await tv.text()).includes('Popular 100'));
  await open('library');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('View all opens every title of a row, and filters narrow them down', async () => {
  const open = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  const names = () => tv.page.evaluate(() => [...document.querySelectorAll('.poster .name')].map((node) => node.textContent));
  const choose = async (filter, name) => {
    await tv.page.evaluate((filter) => document.querySelector(`[data-id="filter:${filter}"]`).focus(), filter);
    await tv.key('Enter');
    await tv.page.evaluate((name) => [...document.querySelectorAll('.choice button')].find((node) => node.textContent === name).click(), name);
  };
  // Up reaches the button beside a heading. Down goes past it.
  await tv.page.evaluate(() => document.querySelector('[data-id="show:show:7"]').focus());
  await tv.key('ArrowDown');
  assert.equal(await focused(), 'movie:movie:0');
  await tv.key('ArrowUp');
  assert.equal(await focused(), 'view:Movies');
  await tv.key('Enter');
  await until('all movies', async () => (await names()).length === 70);
  await choose('theme', 'Ocean');
  assert.deepEqual(await names(), ['Movie 0', 'Movie 1']);
  assert.equal(await focused(), 'filter:theme');
  await choose('decade', '1980s');
  assert.match(await tv.text(), /Nothing matches these filters/);
  await open('filter:clear');
  assert.equal((await names()).length, 70);
  await tv.key('Escape');
  await open('more');
  await tv.key('Enter');
  await choose('state', 'Unwatched');
  assert.equal((await names()).length, 70, 'the show has been started');
  await choose('state', 'Watched or not');
  await choose('details', 'Without details');
  assert.match(await tv.text(), /Nothing matches these filters/);
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('searching marks what is in TorBox, and shows the seasons of what is not', async () => {
  await tv.page.evaluate(() => document.querySelector('[data-id="search"]').click());
  assert.equal(await tv.page.evaluate(() => document.activeElement.tagName), 'INPUT');
  await tv.page.keyboard.type('sea');
  await until('the results', async () => (await tv.text()).includes('Sea Shore'));
  assert.match(await tv.text(), /2020, in TorBox/);
  assert.doesNotMatch(await tv.text(), /Sample Actor/);
  // A message from the service does not take the focus from the field.
  ipad.send('positions', { records: [{ file: 'torrent:8:4', title: 'x', folder: '', position: 130, duration: 300, watched: false, changed: Date.now(), device: '' }] });
  await sleep(200);
  assert.equal(await tv.page.evaluate(() => document.activeElement.tagName), 'INPUT');
  await tv.key('Enter');
  await tv.key('ArrowRight');
  await tv.key('Enter');
  await until('the episodes', async () => /Not in TorBox/.test(await tv.text()) && /Low tide/.test(await tv.text()));
  await tv.key('Escape');
  await until('the search again', async () => (await tv.text()).includes('Sea Shore'));
  await tv.key('ArrowLeft');
  await tv.key('Enter');
  await until('the page of the show in TorBox', async () => /Resume S2 E1/.test(await tv.text()));
  for (let press = 0; press < 2; press += 1) await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('a title that is not in TorBox can be marked as watched', async () => {
  const menu = async (id) => {
    await tv.page.evaluate((name) => {
      const node = document.querySelector(`[data-id="${name}"]`);
      node.focus();
      node.dispatchEvent(new Event('hold'));
    }, id);
    return tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).map((node) => node.textContent));
  };
  const choose = (name) => tv.page.evaluate((text) => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === text).click(), name);
  const isTicked = (id) => tv.page.evaluate((name) => !!document.querySelector(`[data-id="${name}"] .watched`), id);
  const search = async (text) => {
    await tv.page.evaluate(() => document.querySelector('[data-id="search"]').click());
    await tv.page.keyboard.type(text);
  };
  /** What the iPad hears of the next mark. */
  const marked = async () => (await ipad.next('positions')).records.map(({ file, watched }) => [file, watched]);

  await search('sea');
  await until('the results', () => tv.page.evaluate(() => !!document.querySelector('[data-id="found:show:9"]')));
  assert.deepEqual(await menu('found:show:9'), ['Add to Library', 'Mark show as watched']);
  ipad.received.length = 0;
  await choose('Mark show as watched');
  assert.deepEqual(await marked(), [['link:19:100001', true], ['link:19:100002', true]], 'every episode, without the special');
  await until('the tick', () => isTicked('found:show:9'));
  assert.deepEqual(await menu('found:show:9'), ['Add to Library', 'Mark show as unwatched']);
  await tv.key('Escape');

  // On its page, an episode and a season have the menu too.
  await tv.page.evaluate(() => document.querySelector('[data-id="found:show:9"]').click());
  await until('the episodes', () => isTicked('episode:1:2'));
  assert.deepEqual(await menu('episode:1:2'), ['Add to Library', 'Mark as unwatched']);
  ipad.received.length = 0;
  await choose('Mark as unwatched');
  assert.deepEqual(await marked(), [['link:19:100002', false]]);
  await until('the mark to go', async () => !(await isTicked('episode:1:2')));
  assert.deepEqual(await menu('season:1'), ['Mark season 1 as watched', 'Mark season 1 as unwatched']);
  await choose('Mark season 1 as unwatched');
  await until('the other mark to go', async () => !(await isTicked('episode:1:1')));
  await tv.key('Escape');
  await until('the results', () => tv.page.evaluate(() => !!document.querySelector('[data-id="found:show:9"]')));
  assert.ok(!(await isTicked('found:show:9')));

  // Without the list of episodes, nothing is marked, and the TV says so.
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  await search('fog');
  await until('the other show', () => tv.page.evaluate(() => !!document.querySelector('[data-id="found:show:10"]')));
  await menu('found:show:10');
  await choose('Mark show as watched');
  await until('the message', async () => (await tv.text()).includes('so nothing was marked'));
  await choose('OK');
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));

  await search('matrix');
  await until('the movie', () => tv.page.evaluate(() => !!document.querySelector('[data-id="found:movie:603"]')));
  await menu('found:movie:603');
  ipad.received.length = 0;
  await choose('Mark as watched');
  assert.deepEqual(await marked(), [['link:1206:0', true]]);
  await until('the tick', () => isTicked('found:movie:603'));
  await menu('found:movie:603');
  await choose('Mark as unwatched');
  await until('the tick to go', async () => !(await isTicked('found:movie:603')));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('the local library is shared between the TV and its devices', async () => {
  const has = (id) => tv.page.evaluate((name) => !!document.querySelector(`[data-id="${name}"]`), id);
  const press = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  const menu = async (id) => {
    await tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).dispatchEvent(new Event('hold')), id);
    return tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).map((node) => node.textContent));
  };
  const choose = (name) => tv.page.evaluate((text) => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === text).click(), name);
  const home = async () => { while (!(await has('more'))) await tv.key('Escape'); };
  await home();
  await tv.call('showLibrary', { source: 'local' });
  await until('the empty library', async () => (await tv.text()).includes('Your local library is empty'));

  // A title of Explore is added on the TV, and the iPad hears of it. Without addons, its menu has only the mark besides.
  ipad.received.length = 0;
  await press('explore');
  await until('the lists', () => has('trending-movie:movie:100'));
  assert.deepEqual(await menu('trending-movie:movie:100'), ['Add to Library', 'Mark as watched']);
  await choose('Add to Library');
  const [added] = (await ipad.next('local')).entries;
  assert.equal(added.id, 'movie:100');
  assert.equal(added.name, 'Popular 100');
  assert.deepEqual([added.genres, added.year, added.poster], [['Drama'], 1974, '/x100.jpg']);
  assert.ok(Math.abs(added.changed - Date.now()) < 3000);
  assert.deepEqual(await menu('trending-movie:movie:100'), ['Remove from Library', 'Mark as watched']);
  await tv.key('Escape');

  // The iPad adds a show that is in TorBox too. It keeps its files, so that it plays.
  await home();
  await until('the movie', () => has('movie:movie:100'));
  ipad.send('local', { entries: [
    { id: 'show:7', changed: Date.now(), name: 'Sea Life', year: 2020, genres: ['Animation'], themes: ['ocean'] },
    { id: 'folder:1', changed: Date.now(), name: 'Not a title' }, { id: 'movie:5', changed: 'x', name: 'No time' }, null,
    { id: 'movie:603', changed: Date.now(), name: 'Sample Matrix', poster: '"><script>' },
  ] });
  await until('the show', () => has('show:show:7'));
  assert.ok(await has('movie:movie:603'));
  assert.ok(!(await tv.text()).includes('Not a title') && !(await tv.text()).includes('No time'));
  const items = await menu('show:show:7');
  assert.match(items[0], /^Play S\d E\d$/);
  assert.deepEqual(items.slice(1, 3), ['Remove from Library', 'TorBox']);
  await tv.key('Escape');

  // Another device, whose clock is an hour slow, gets the whole list on its own clock.
  const slow = Date.now() - 3600000;
  await iphone.connect();
  iphone.received.length = 0;
  await iphone.hello({ time: slow });
  const { entries } = await iphone.next('local');
  assert.deepEqual(entries.map(({ id }) => id).sort(), ['movie:100', 'movie:603', 'show:7']);
  assert.ok(entries.every(({ changed }) => Math.abs(changed - slow) < 60000));
  assert.equal(entries.find(({ id }) => id === 'movie:603').poster, undefined);

  // It removes the movie. The TV and the iPad follow, and an old copy of it does not bring it back.
  ipad.received.length = 0;
  iphone.send('local', { entries: [{ id: 'movie:603', changed: Date.now() - 3600000 + 50, removed: true }] });
  const [removed] = (await ipad.next('local')).entries;
  assert.deepEqual([removed.id, removed.removed], ['movie:603', true]);
  assert.ok(Math.abs(removed.changed - Date.now()) < 60000);
  await until('the movie to go', async () => !(await has('movie:movie:603')));
  ipad.send('local', { entries: [{ id: 'movie:603', changed: removed.changed - 30000, name: 'Sample Matrix' }] });
  await sleep(300);
  assert.ok(!(await has('movie:movie:603')));
  iphone.close();

  // What it is about arrives later, and is not lost when the title comes again without it.
  ipad.send('local', { entries: [{ ...added, themes: ['heist'], language: 'en' }] });
  await until('the themes', async () => (await tv.call('local')).entries.find(({ id }) => id === 'movie:100').themes?.[0] === 'heist');

  // The page of a title has the button too. A title that was removed there leaves the library.
  await press('movie:movie:100');
  await until('its page', async () => (await tv.text()).includes('Remove from Library'));
  await press('keep');
  await until('the other button', async () => (await tv.text()).includes('Add to Library'));
  await home();
  await until('the movie to go', async () => !(await has('movie:movie:100')));
  assert.ok(await has('show:show:7'));

  // The TorBox library is as it was, and has the same menus.
  await tv.call('showLibrary', { source: 'torbox' });
  await until('the TorBox library', async () => (await tv.text()).includes('View all 70'));
  assert.equal((await menu('movie:movie:1'))[1], 'Add to Library');
  await tv.key('Escape');
});

test('an intro can be skipped, and the credits lead to the next video', async () => {
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  skips.reply = { intro: [{ start_ms: 90000, end_ms: 150000 }], credits: [{ start_ms: 240000, end_ms: 280000 }], recap: [{ start_ms: null, end_ms: null }], preview: 'odd' };
  ipad.received.length = 0;
  ipad.send('handoff', video({ file: 'torrent:7:1', next: [{ file: 'torrent:7:2', title: 'Sea Life, S1 E2' }] }));
  await until('the button', async () => (await tv.text()).includes('Skip intro'), 15000);
  assert.match(skips.asked.pop(), /^\/v4\/media\?tmdb_id=7&season=1&episode=1&duration_ms=\d{6}$/);
  assert.equal(await focused(), 'pause', 'the panel comes first');
  await tv.key('ArrowUp');
  assert.equal(await focused(), 'offer', 'and Up reaches the button');
  await tv.key('Escape');
  assert.equal(await focused(), 'offer', 'which has the focus without the panel');
  await tv.key('Enter');
  await until('the end of the intro', async () => (await tv.video()).time >= 150);
  assert.doesNotMatch(await tv.text(), /Skip intro/);
  // The audio track and subtitles chosen here carry on to the next episode.
  ipad.send('control', { action: 'audio', value: 1 });
  ipad.send('control', { action: 'subtitle', value: 'text:0' });
  await ipad.next('state', (body) => body.audio === 1 && body.subtitle === 'text:0');
  // Back puts the button away and does not stop the video.
  ipad.send('control', { action: 'seek', value: 245 });
  await until('the other button', async () => (await focused()) === 'offer' && (await tv.text()).includes('Next episode'));
  await tv.key('Escape');
  assert.doesNotMatch(await tv.text(), /Next episode/);
  assert.equal((await tv.video()).count, 1);
  // It is there again with the panel.
  await tv.key('ArrowUp');
  await tv.key('ArrowUp');
  assert.equal(await focused(), 'offer');
  ipad.received.length = 0;
  await tv.key('Enter');
  const { records } = await ipad.next('positions', (body) => body.records[0].file === 'torrent:7:1' && body.records[0].watched);
  assert.ok(records[0].position < 270, 'watched, although it was not at 90% yet');
  const next = await ipad.next('state', (body) => body.file === 'torrent:7:2' && playing(body), 20000);
  assert.equal(next.audio, 1, 'the chosen audio track carries on');
  assert.equal(next.subtitle, 'text:0', 'the chosen subtitles carry on');
  skips.reply = null;
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
});

test('the skip-times menu lists the found parts with their times, and changes nothing', async () => {
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  const openMenu = async () => {
    await until('the panel', async () => (await focused()) === 'pause', 15000);
    await tv.page.evaluate(() => document.querySelector('[data-id="skiptimes"]').click());
  };
  skips.reply = { recap: [{ start_ms: 20000, end_ms: 60000 }], intro: [{ start_ms: 90000, end_ms: 150000 }], credits: [{ start_ms: 240000, end_ms: 300000 }] };
  ipad.send('handoff', video({ file: 'usenet:9:40', title: 'Movie 40', position: 10, next: [] }));
  await openMenu();
  await until('the skip times', async () => (await tv.text()).includes('Intro 1:30–2:30'));
  const rows = await tv.page.evaluate(() => Array.from(document.querySelectorAll('.menu .item.read'), (node) => node.textContent));
  assert.deepEqual(rows, ['Recap 0:20–1:00', 'Intro 1:30–2:30', 'Credits 4:00–5:00']);
  assert.equal(await focused(), 'skip-0', 'the first row is focused');
  // Choosing a row only closes the menu; the video stays where it was.
  await tv.key('Enter');
  await until('the menu to close', () => tv.page.evaluate(() => !document.querySelector('.menu')));
  assert.equal(await focused(), 'skiptimes', 'the button gets the focus back');
  const time = (await tv.video()).time;
  assert.ok(time >= 10 && time < 20, `the video did not move: ${time}`);
  // A video without skip times says so.
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  skips.reply = null;
  skips.reply = { error: 'Not found' };
  ipad.send('handoff', video({ file: 'usenet:9:41', title: 'Movie 41', position: 10, next: [] }));
  await openMenu();
  await until('the answer', async () => (await tv.text()).includes('No skip times found.'));
  const none = await tv.page.evaluate(() => Array.from(document.querySelectorAll('.menu .item.read'), (node) => node.dataset.id));
  assert.deepEqual(none, ['skip-none']);
  await tv.key('Enter');
  await until('the menu to close', () => tv.page.evaluate(() => !document.querySelector('.menu')));
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  skips.reply = null;
});

test('SkipDB and IntroDB fill in what TheIntroDB does not have', async () => {
  skips.others.length = 0;
  skips.reply = { intro: [{ start_ms: 90000, end_ms: 150000 }] };
  skips.skipDB = { segments: { intro: { start_ms: 1000, end_ms: 9000, match: 'exact' }, recap: null, outro: { start_ms: 240000, end_ms: 300000, match: 'exact' }, preview: null } };
  skips.introDB = { intro: null, recap: { start_ms: 20000, end_ms: 60000 }, outro: { start_ms: 200000, end_ms: 230000 } };
  ipad.send('handoff', video({
    file: 'torrent:107:1', position: 10, next: [],
    source: { id: 'show:7', name: 'Sea Life', kind: 'show', season: 1, episode: 1, provider: 'Sample Addon' },
  }));
  await until('the panel', () => tv.page.evaluate(() => document.activeElement.dataset.id === 'pause'), 15000);
  await tv.page.evaluate(() => document.querySelector('[data-id="skiptimes"]').click());
  await until('the skip times', async () => (await tv.text()).includes('Intro 1:30–2:30'));
  const rows = await tv.page.evaluate(() => Array.from(document.querySelectorAll('.menu .item.read'), (node) => node.textContent));
  assert.deepEqual(rows, ['Recap 0:20–1:00', 'Intro 1:30–2:30', 'Credits 4:00–5:00']);
  assert.deepEqual(skips.others.sort(), [
    '/introdb/segments?imdb_id=tt0000007&season=1&episode=1',
    '/skipdb/api/segments?imdb_id=tt0000007&season=1&episode=1&duration=300',
  ]);
  [skips.reply, skips.skipDB, skips.introDB] = [null, null, null];
  await tv.key('Escape');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
});

/** Plays the last seconds of a file until it ends, then goes back to the library. */
async function finish(file) {
  ipad.received.length = 0;
  ipad.send('handoff', video({ file, position: 296, next: [] }));
  await ipad.next('state', (body) => body.status === 'ended', 20000);
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
}

test('Trakt shows what plays on the TV, and gets one play when it is finished', async () => {
  assert.equal((await ipad.hello()).body.trakt, false);
  // This sign-in has almost ended, so the TV renews it by itself.
  ipad.send('trakt.set', { clientId: 'sample-client', access: 'access-1', refresh: 'refresh-1', expiresIn: 60 });
  assert.equal((await ipad.next('trakt')).signedIn, true);
  ipad.send('handoff', video({ file: 'torrent:7:1' }));
  await until('Trakt to show it', () => trakt.showing, 15000);
  assert.deepEqual(trakt.showing.show, { ids: { tmdb: 7 } });
  assert.deepEqual(trakt.showing.episode, { season: 1, number: 1 });
  assert.ok(Math.abs(trakt.showing.progress - 34) < 2, `progress ${trakt.showing.progress}`);
  assert.equal(trakt.asked.filter((path) => path.includes('/oauth/')).length, 1);
  ipad.send('control', { action: 'pause' });
  await until('the pause', () => !trakt.showing, 15000);
  assert.equal(trakt.places.length, 1);
  assert.equal(trakt.plays.length, 0);
  await finish('torrent:7:1');
  await until('the play', () => trakt.plays.length, 15000);
  const { show, episode: told, watched_at } = trakt.plays[0];
  assert.deepEqual([show.ids.tmdb, told.season, told.number], [7, 1, 1]);
  assert.ok(Math.abs(Date.parse(watched_at) - Date.now()) < 15000);
  // Showing it as playing leaves no place at the very end.
  await until('the place to go', () => !trakt.places.length && !trakt.showing);
});

test('a video that moves back to the iPad is left to the iPad', async () => {
  trakt.asked.length = 0;
  ipad.send('handoff', video({ file: 'usenet:9:5', position: 280 }));
  await until('Trakt to show it', () => trakt.showing?.movie, 15000);
  ipad.received.length = 0;
  ipad.send('control', { action: 'stop', value: 'moved' });
  await ipad.next('state', (body) => body.status === 'idle');
  await sleep(5500);
  assert.ok(trakt.showing, 'the TV says nothing about a pause');
  assert.equal(trakt.plays.length, 1, 'nor about a play, although it was past 90%');
  trakt.showing = null;
});

test('a play that Trakt already has is not added again, and one it could not take waits', async () => {
  trakt.plays.push({ movie: { ids: { tmdb: 6 } }, watched_at: new Date(Date.now() - 30000).toISOString() });
  await finish('usenet:9:6');
  await until('the question', async () => (await tv.call('log')).events.some((event) => event.includes('was there already')), 15000);
  assert.equal(trakt.plays.length, 2);
  trakt.down = true;
  await finish('usenet:9:8');
  await sleep(3000);
  assert.equal(trakt.plays.length, 2);
  // The next test restarts the service.
});

test('the service carries on when the app closes, and everything survives a restart', async () => {
  const { certificate } = ipad;
  ipad.received.length = 0;
  await tv.closeApp();
  await until('the app to be reported closed', async () => (await ipad.hello()).body.appOpen === false);
  assert.equal((await ipad.reply('handoff', video())).body.reason, 'appClosed');
  await tv.stopService();
  trakt.down = false;
  await tv.startService();
  await tv.openApp();
  await until('the cards', async () => (await tv.text()).includes('Continue Watching'));
  assert.ok(!(await tv.text()).includes('From the phone'), 'a video outside the library is left out');
  await ipad.connect();
  const { body } = await ipad.hello();
  assert.equal(ipad.certificate, certificate, 'the TV has the same identity');
  assert.equal(body.hasKey, true);
  assert.equal(body.library, 'one');
  assert.equal(body.trakt, true);
  const local = (await ipad.next('local')).entries;
  assert.ok(local.some(({ id, removed }) => id === 'show:7' && !removed) && local.some(({ id, removed }) => id === 'movie:100' && removed));
  await until('the play that waited', () => trakt.plays.some(({ movie }) => movie?.ids.tmdb === 8), 15000);
  assert.equal(trakt.plays.length, 3);
  await until('the library', async () => (await tv.text()).includes('View all 70'));
});

test('marks of a show that is not in TorBox reach Trakt together', async () => {
  const before = trakt.plays.length;
  const files = [1, 2].map((number) => ({ file: `link:19:10000${number}`, title: `Sea Shore, S1 E${number}`, folder: 'Sea Shore' }));
  trakt.asked.length = 0;
  await tv.call('mark', { files, watched: true });
  await until('the plays', () => trakt.plays.length === before + 2, 15000);
  assert.deepEqual(trakt.plays.splice(before).map(({ show, episode }) => [show.ids.tmdb, episode.season, episode.number]), [[9, 1, 1], [9, 1, 2]]);
  assert.equal(trakt.asked.filter((path) => path.includes('sync/history')).length, 1);
  await tv.call('mark', { files, watched: false });
});

test('Stremio addons are kept from the iPad, shown on the TV, and play a title that is not in TorBox', async () => {
  const address = `http://localhost:${addon.port}`;
  addon.streams.tt0133093 = [
    {
      name: '[TB+] Sample Addon\n4k HDR',
      title: 'Sample Matrix 1999 2160p HDR\n👤 120 💾 18.45 GB',
      // As Torrentio answers when a TorBox key is configured: a resolve link, without an infoHash.
      url: 'https://torrentio.strem.fun/resolve/torbox/key/61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9/Sample.Matrix.2160p.mkv/1/Sample.Matrix.2160p.mkv',
      behaviorHints: { filename: 'Sample.Matrix.2160p.mkv' },
    },
    {
      name: 'Sample Addon\n1080p',
      title: 'Sample Matrix 1999 1080p\n👤 20 💾 3 GB',
      infoHash: '03dd34fea0ff15a451c1723062a901aa3a0ad458',
      fileIdx: 1,
      behaviorHints: { filename: 'Sample.Matrix.1080p.mkv' },
    },
  ];
  box.cached.add('61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9');
  box.added.length = 0;

  // The TV keeps the addons the iPad sends, and tells it what it has.
  ipad.send('stremio.set', { addons: [{ address, name: 'Sample Addon' }] });
  await until('the addons to be kept', async () => (await ipad.hello()).body.stremio?.length === 1);
  assert.equal((await ipad.hello()).body.stremio[0].name, 'Sample Addon');

  // The addons page lists it, and Test asks its manifest again.
  await tv.page.evaluate(() => document.querySelector('[data-id="settings"]').click());
  await tv.page.evaluate(() => document.querySelector('[data-id="addons"]').click());
  await until('the addons page', async () => (await tv.text()).includes('Stremio addons') && (await tv.text()).includes('Sample Addon'));
  await tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).click(), `addon:test:${address}`);
  await until('the answer', async () => (await tv.text()).includes('Sample Addon is answering.'));
  await tv.key('Escape');
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));

  // Search finds a movie that is not in TorBox. Its page offers Play through the addons.
  await tv.page.evaluate(() => document.querySelector('[data-id="search"]').click());
  await tv.page.keyboard.type('matrix');
  await until('the result', async () => (await tv.text()).includes('Sample Matrix'));
  await tv.page.evaluate(() => document.querySelector('[data-id="found:movie:603"]').click());
  await until('the page of the movie', async () => (await tv.text()).includes('Sample Matrix') && (await tv.text()).includes('Play'));
  assert.doesNotMatch(await tv.text(), /Not in TorBox/);
  assert.doesNotMatch(await tv.text(), /Via Stremio addons/);
  assert.equal(await tv.page.evaluate(() => document.activeElement.dataset.id), 'addon-play', 'Play comes first');
  const order = await tv.page.evaluate(() => [...document.querySelectorAll('button')].map((node) => node.dataset.id));
  assert.ok(order.indexOf('back') > order.indexOf('addon-play'), 'Back is on the right of Play');

  // Play asks the addons, by IMDb's ID, which every addon knows.
  movies.asked.length = 0;
  addon.asked.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="addon-play"]').click());
  await until('the streams', async () => (await tv.text()).includes('Sample Matrix 1999 2160p HDR') && (await tv.text()).includes('Sample Matrix 1999 1080p'));
  const list = await tv.text();
  assert.match(list, /👤 120/);
  assert.match(list, /18 GB/);
  assert.match(list, /4K, HDR/);
  assert.match(list, /Sample Addon/);
  assert.deepEqual(addon.asked, ['/stream/movie/tt0133093.json'], 'one question is enough');
  assert.ok(movies.asked.some((path) => path.includes('/3/movie/603/external_ids')));

  // The cached stream is added with add_only_if_cached, and the TV plays it.
  box.slow = 800;
  ipad.received.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="stream:0"]').click());
  await until('the wait', async () => (await tv.text()).includes('Adding to Torbox, please wait.'));
  const started = await ipad.next('state', (body) => body.status === 'playing' && body.file === 'torrent:100:1', 20000);
  assert.equal(started.title, 'Sample Matrix');
  assert.equal(box.added[0].cachedOnly, true);
  assert.equal(box.added[0].queued, false);
  box.slow = 0;
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // Back to the movie, then the stream that is not cached: queued, started, and played when TorBox has it.
  await until('the page of the movie again', async () => (await tv.text()).includes('Sample Matrix') && !(await tv.text()).includes('Not in TorBox'));
  await tv.page.evaluate(() => document.querySelector('[data-id="addon-play"]').click());
  await until('the streams again', async () => (await tv.text()).includes('Sample Matrix 1999 1080p'));
  box.added.length = 0;
  box.slow = 800;
  ipad.received.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="stream:1"]').click());
  await until('the wait', async () => (await tv.text()).includes('Adding to Torbox, please wait.'));
  const queued = await ipad.next('state', (body) => body.status === 'playing' && body.file === 'torrent:101:1', 20000);
  assert.equal(queued.title, 'Sample Matrix');
  assert.equal(box.added[0].cachedOnly, false);
  assert.equal(box.added[0].queued, true);
  box.slow = 0;
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // The same cached stream again: TorBox says it is already there, and it is found by its hash.
  await until('the page of the movie again', async () => (await tv.text()).includes('Sample Matrix') && !(await tv.text()).includes('Not in TorBox'));
  await tv.page.evaluate(() => document.querySelector('[data-id="addon-play"]').click());
  await until('the streams again', async () => (await tv.text()).includes('Sample Matrix 1999 2160p HDR'));
  ipad.received.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="stream:0"]').click());
  const again = await ipad.next('state', (body) => body.status === 'playing' && body.file === 'torrent:100:1', 20000);
  assert.equal(again.title, 'Sample Matrix');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // The addons page can add and remove one here too.
  await until('the page of the movie again', async () => (await tv.text()).includes('Sample Matrix') && !(await tv.text()).includes('Not in TorBox'));
  await tv.key('Escape');
  await until('the search', async () => (await tv.text()).includes('Search'));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  await tv.page.evaluate(() => document.querySelector('[data-id="settings"]').click());
  await tv.page.evaluate(() => document.querySelector('[data-id="addons"]').click());
  await until('the addons page', async () => (await tv.text()).includes('Sample Addon'));
  // Removing one is asked first, and Cancel keeps it.
  const remove = () => tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).click(), `addon:remove:${address}`);
  await remove();
  assert.equal(await tv.page.evaluate(() => document.activeElement.textContent), 'Cancel');
  await tv.key('Enter');
  assert.equal((await tv.call('addons')).addons.length, 1);
  await remove();
  await tv.key('ArrowUp');
  await tv.key('Enter');
  await until('the addon to go', async () => (await tv.text()).includes('No addons added yet'));
  await tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).click(), 'addon:address');
  await tv.page.keyboard.type(address);
  await tv.page.evaluate(() => document.querySelector('[data-id="addon:add"]').click());
  await until('the addon to be added', async () => (await tv.text()).includes('Sample Addon was added.'));
  await tv.key('Escape');
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('streams appear as each addon answers, the filters stay for the next title, and an addon’s own link plays', async () => {
  const [address, slowAddress] = [addon, slowAddon].map(({ port }) => `http://localhost:${port}`);
  const ids = (area) => tv.page.evaluate((area) => [...document.querySelectorAll(`${area} button`)].map((node) => node.dataset.id ?? node.textContent), area);
  const names = () => tv.page.evaluate(() => [...document.querySelectorAll('.streams .stream .detail')].map((node) => node.textContent));
  const click = (selector) => tv.page.evaluate((selector) => document.querySelector(selector).click(), selector);
  const pick = async (filter, name) => {
    await tv.page.evaluate((id) => document.querySelector(`.streams [data-id="${id}"]`).focus(), `filter:${filter}`);
    await tv.key('Enter');
    await tv.page.evaluate((name) => [...document.querySelectorAll('.choice:last-child .file')].find((node) => node.textContent.replace('✓ ', '') === name).click(), name);
  };
  const focused = () => tv.page.evaluate(() => document.activeElement.querySelector('.detail')?.textContent ?? document.activeElement.dataset.id);
  const link = (port, name) => `http://localhost:${port}/playback/sample/${name}`;
  addon.streams.tt0133093 = [
    { name: '[TB⚡] Sample Addon 1080p', description: 'x\n🌐 English + Hindi', url: link(addon.port, 'a'), behaviorHints: { filename: 'Quick.1080p.mkv' } },
    { name: '[RD⚡] Sample Addon 720p', description: 'x', url: link(addon.port, 'b'), behaviorHints: { filename: 'Quick.720p.mkv' } },
  ];
  slowAddon.streams.tt0133093 = [
    { name: '[RD⚡] Slow Addon 4K', description: 'x\n📝 English', url: link(slowAddon.port, 'c'), behaviorHints: { filename: 'Slow.2160p.mkv' } },
    { name: '[❌] Slow Addon', description: 'One of its sources did not answer.', externalUrl: 'https://example.com' },
  ];
  slowAddon.delay = 2500;
  ipad.send('stremio.set', { addons: [{ address, name: 'Sample Addon' }, { address: slowAddress, name: 'Slow Addon' }] });
  await until('the addons to be kept', async () => (await ipad.hello()).body.stremio?.length === 2);
  await click('[data-id="search"]');
  await tv.page.keyboard.type('matrix');
  await until('the result', async () => (await tv.text()).includes('Sample Matrix'));
  await click('[data-id="found:movie:603"]');
  await until('the page of the movie', async () => (await ids('.library')).includes('addon-play'));
  await click('[data-id="addon-play"]');

  // The quick addon's streams are there while the slow one is still busy.
  await until('the first streams', async () => (await names()).length === 2);
  assert.deepEqual(await names(), ['Quick.1080p.mkv', 'Quick.720p.mkv']);
  assert.match(await tv.text(), /Waiting for Slow Addon…/);
  assert.match(await tv.text(), /🇬🇧 🇮🇳/);
  assert.equal(await focused(), 'Quick.1080p.mkv');
  // Once the remote has been used, the focus stays on its stream when others come in above it.
  await tv.key('ArrowDown');
  assert.equal(await focused(), 'Quick.720p.mkv');
  await until('the slow streams', async () => (await names()).length === 3);
  assert.deepEqual(await names(), ['Slow.2160p.mkv', 'Quick.1080p.mkv', 'Quick.720p.mkv'], 'the best first');
  assert.equal(await focused(), 'Quick.720p.mkv');
  assert.doesNotMatch(await tv.text(), /Waiting for/);
  assert.match(await tv.text(), /Slow Addon: One of its sources did not answer\./);
  assert.match(await tv.text(), /Real-Debrid/);
  assert.equal(await tv.page.evaluate(() => document.querySelectorAll('.stream .icon').length), 1, 'the subtitle mark');

  // One service from every addon, one addon, and both at once.
  await pick('service', 'Real-Debrid');
  await until('the filter', async () => (await names()).length === 2);
  assert.deepEqual(await names(), ['Slow.2160p.mkv', 'Quick.720p.mkv']);
  assert.equal(await focused(), 'filter:service');
  await pick('addon', 'Sample Addon');
  await until('both filters', async () => (await names()).length === 1);
  assert.deepEqual(await names(), ['Quick.720p.mkv']);
  await pick('service', 'All debrid services');
  await until('the addon only', async () => (await names()).length === 2);
  if (process.env.SHOT) await tv.page.screenshot({ path: process.env.SHOT });

  // They stay for the next time, also after the app has opened again.
  await tv.key('Escape');
  await until('the list to close', async () => !(await tv.page.evaluate(() => document.querySelector('.streams'))));
  assert.deepEqual((await tv.call('addons')).filter, { addon: address });
  slowAddon.delay = 0;
  await click('[data-id="addon-play"]');
  await until('the kept filter', async () => (await names()).length === 2);
  await sleep(300);
  assert.deepEqual(await names(), ['Quick.1080p.mkv', 'Quick.720p.mkv']);
  await click('.streams [data-id="filter:clear"]');
  await until('everything', async () => (await names()).length === 3);

  // The addon's own link plays without TorBox adding anything, and every device can take it over.
  box.added.length = 0;
  ipad.received.length = 0;
  await click('.streams [data-id="stream:1"]');
  const started = await ipad.next('state', (body) => body.status === 'playing' && body.file === 'link:1206:0', 20000);
  assert.equal(started.title, 'Sample Matrix');
  assert.equal(started.source.link, link(addon.port, 'a'));
  assert.equal(started.source.fileName, 'Quick.1080p.mkv');
  assert.equal(box.added.length, 0);
  assert.equal(addon.played, 1);
  ipad.send('control', { action: 'seek', value: 90 });
  await ipad.next('state', (body) => body.status === 'playing' && body.position >= 89, 20000);
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // It is in Continue Watching, and is asked from the addon again, from where it was left.
  await tv.key('Escape');
  await tv.key('Escape');
  await until('the card', async () => (await ids('.library')).includes('continue:link:1206:0'));
  ipad.received.length = 0;
  await click('[data-id="continue:link:1206:0"]');
  const resumed = await ipad.next('state', (body) => body.status === 'playing' && body.file === 'link:1206:0', 20000);
  assert.ok(resumed.position >= 80, `resumed at ${resumed.position}`);
  assert.equal(addon.played, 2);
  // A link that has expired is replaced by following the addon's link again.
  box.refused.add('large2');
  const renewed = await tv.call('renew', { file: 'link:1206:0', link: 'http://localhost:9200/video/large2' });
  assert.deepEqual([renewed.refused, renewed.link], [true, 'http://localhost:9200/video/large3']);
  box.refused.delete('large2');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // When the addon has no video yet, the TV says so instead of playing the addon's own short video.
  addon.leadsTo = () => `http://localhost:${addon.port}/static/downloading.mp4`;
  await until('the card', async () => (await ids('.library')).includes('continue:link:1206:0'));
  await click('[data-id="continue:link:1206:0"]');
  await until('the message', async () => (await tv.text()).includes('does not lead to the video'));
  await tv.page.evaluate(() => [...document.querySelectorAll('button')].find((node) => node.textContent === 'Choose another stream').click());
  await until('the streams for it', async () => (await names()).length === 3);
  await tv.key('Escape');
  await tv.call('mark', { files: [{ file: 'link:1206:0', title: 'Sample Matrix', folder: 'Sample Matrix' }], watched: false });
  await until('the card to go', async () => !(await ids('.library')).includes('continue:link:1206:0'));
  ipad.send('addons', { entries: [{ id: createHash('sha256').update(slowAddress).digest('hex'), changed: Date.now(), removed: true }] });
  await until('one addon', async () => (await ipad.hello()).body.stremio?.length === 1);
});

test('the devices of a TV share their addons', async () => {
  const entry = (address, name, changed = Date.now()) => ({ id: createHash('sha256').update(address).digest('hex'), changed, address, name });
  const gone = (address, changed = Date.now()) => ({ id: entry(address, '').id, changed, removed: true });
  const known = async () => (await tv.call('addons')).addons.map(({ name }) => name);
  const own = 'https://own.example/key';
  await iphone.connect();
  iphone.received.length = 0;
  assert.equal((await iphone.hello()).body.sharesAddons, true);
  // The iPhone gets what is there, and its own addon from before is added to it.
  const first = await iphone.next('addons');
  assert.ok(first.entries.some(({ name }) => name === 'Sample Addon'));
  assert.ok(first.entries.filter(({ removed }) => removed).every((one) => !('address' in one) && !('name' in one)), 'nothing of the address of a removed addon');
  ipad.received.length = 0;
  iphone.send('addons', { entries: [entry(own, 'Own Addon', 1)] });
  assert.deepEqual((await ipad.next('addons')).entries.map(({ address, name }) => [address, name]), [[own, 'Own Addon']]);
  assert.deepEqual(await known(), ['Sample Addon', 'Own Addon']);
  // Removed on one device, it goes everywhere, and a list from before does not bring it back.
  iphone.received.length = 0;
  ipad.send('addons', { entries: [gone(own)] });
  assert.deepEqual((await iphone.next('addons')).entries.map(({ removed, address }) => [removed, address]), [[true, undefined]]);
  iphone.send('addons', { entries: [entry(own, 'Own Addon', 1)] });
  iphone.send('stremio.set', { addons: [{ address: own, name: 'Own Addon' }] });
  // An address that does not belong to its ID is not taken.
  iphone.send('addons', { entries: [{ ...entry(own, 'Wrong'), address: 'https://other.example' }, null, { id: 'x' }] });
  // Nor is an empty list of an older app a removal of everything.
  iphone.send('stremio.set', { addons: [] });
  await iphone.hello();
  assert.deepEqual(await known(), ['Sample Addon']);
  // Removed on the TV, the devices hear of it, and adding it again later counts.
  iphone.send('addons', { entries: [entry(own, 'Own Addon', Date.now() + 1)] });
  await until('the addon again', async () => (await known()).length === 2);
  ipad.received.length = 0;
  await tv.call('removeAddon', { address: own });
  assert.equal((await ipad.next('addons')).entries[0].removed, true);
  assert.deepEqual(await known(), ['Sample Addon']);
  iphone.close();
});

test('a movie or episode keeps its place when it plays from another source', async () => {
  const now = Date.now() + 500000;
  const record = (file, position, changed, watched = false) => ({ file, title: 'Sea Life', folder: 'Sea Life', position, duration: 600, watched, changed, device: 'iPad' });
  const start = async (file, source) => (await tv.call('open', { file, source })).handoff.position;
  const source = { id: 'show:7', name: 'Sea Life', kind: 'show', season: 1, episode: 2, provider: 'Other Addon' };
  // From an addon's own link to the file in TorBox, a little earlier.
  ipad.send('positions', { records: [record('link:15:100002', 300, now)] });
  await until('the place', async () => (await tv.call('watched')).watched['link:15:100002']?.position === 300);
  assert.equal(await start('torrent:7:2'), 290);
  // From there to a torrent of another addon, which the library does not know.
  ipad.send('positions', { records: [record('torrent:7:2', 400, now + 1)] });
  await until('the place', async () => (await tv.call('watched')).watched['torrent:7:2']?.position === 400);
  assert.equal(await start('torrent:7:2'), 400, 'the same source starts exactly there');
  assert.equal(await start('torrent:99:1', source), 390);
  assert.equal(await start('torrent:99:1', { ...source, episode: 1 }) === 390, false, 'another episode has its own place');
  // Once it was watched to the end anywhere, it starts at the beginning.
  ipad.send('positions', { records: [record('link:15:100002', 590, now + 2, true)] });
  await until('the mark', async () => (await tv.call('watched')).watched['link:15:100002']?.watched);
  assert.equal(await start('torrent:7:2'), 0);
  ipad.send('control', { action: 'stop' });
});

test('a bad addon address is refused, and an unknown one does not answer with its name', async () => {
  const bad = await tv.call('addAddon', { address: 'not an address' });
  assert.equal(bad.returnValue, false);
  assert.equal(bad.errorCode, 'badUrl');
  const unknown = await tv.call('testAddon', { address: 'http://localhost:1' });
  assert.equal(unknown.returnValue, false);
});

test('every season and episode is shown, with Specials and their length filter', async () => {
  const open = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  const hold = async (id) => {
    await tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).focus(), id);
    await tv.page.keyboard.down('Enter');
    await tv.page.keyboard.down('Enter');
    await until('the menu', () => tv.page.evaluate(() => document.querySelector('.choice')));
    await tv.page.keyboard.up('Enter');
    return tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button'), (node) => node.textContent));
  };
  // Back to the show in TorBox, with its TorBox seasons and the ones only The Movie Database has.
  await open('search');
  await tv.page.keyboard.type('sea life');
  await until('the result', () => tv.page.evaluate(() => !!document.querySelector('[data-id="found:show:7"]')));
  await open('found:show:7');
  // The seasons in TorBox show at once, and the others when The Movie Database answers.
  await until('every season', () => tv.page.evaluate(() => !!document.querySelector('[data-id="season:0"]')));
  const seasons = await tv.page.evaluate(() => Array.from(document.querySelectorAll('[data-id^="season:"]'), (node) => node.dataset.id));
  assert.deepEqual(seasons, ['season:1', 'season:2', 'season:3', 'season:0'], 'Specials come last, as before');
  assert.match(await tv.text(), /3 seasons/, 'Specials are not counted as a season');
  // Season 3 has no file in TorBox, but its episode comes from The Movie Database and asks the addons for streams.
  await open('season:3');
  await until('the episode not in TorBox', async () => (await tv.text()).includes('Deep water'));
  assert.equal(await tv.page.evaluate(() => document.querySelector('[data-id="episode:3:1"]')?.textContent.includes('Deep water')), true);
  addon.streams['tt0000007:3:1'] = [{ name: 'Sample Addon\n1080p', title: 'Sample Matrix 1999 1080p\n👤 20 💾 3 GB', infoHash: '03dd34fea0ff15a451c1723062a901aa3a0ad458', fileIdx: 1, behaviorHints: { filename: 'Deep.water.mkv' } }];
  await tv.page.evaluate(() => document.querySelector('[data-id="episode:3:1"]').click());
  await until('the streams for the episode', async () => (await tv.text()).includes('Sample Matrix 1999 1080p'));
  await tv.key('Escape');
  await until('the show again', async () => (await tv.text()).includes('Deep water'));
  // Season 1 shows the episodes The Movie Database has that are not in TorBox.
  await open('season:1');
  await until('the episodes of season 1', async () => (await tv.text()).includes('Stream only'));
  assert.equal(await tv.page.evaluate(() => document.querySelector('[data-id="episode:1:3"]')?.textContent.includes('Stream only')), true);
  // The first episode's first release is below its runtime.
  const air = await tv.page.evaluate(() => document.querySelector('[data-id="episode:1:1"] .air')?.textContent);
  assert.match(air, /^First released .*2020$/);
  // Specials are listed below the episodes, with a length filter beside the season buttons.
  assert.match(await tv.text(), /Specials/);
  assert.equal(await tv.page.evaluate(() => document.querySelector('[data-id="episode:0:1"] .name')?.textContent), 'Behind the scenes');
  assert.equal(await tv.page.evaluate(() => document.querySelector('[data-id="episode:0:2"] .name')?.textContent), 'Holiday special');
  assert.equal(await tv.page.evaluate(() => document.querySelector('[data-id="episode:0:3"] .name')?.textContent), 'Making of the sea');
  assert.equal(await tv.page.evaluate(() => !!document.querySelector('[data-id="length"]')), true);
  await open('length');
  await until('the lengths', async () => (await tv.text()).includes('Under 30 min'));
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent.includes('Under 30 min')).click());
  await until('the short special only', async () => (await tv.text()).includes('Behind the scenes') && !(await tv.text()).includes('Holiday special'));
  assert.equal(await tv.page.evaluate(() => !!document.querySelector('[data-id="episode:0:1"]') && !document.querySelector('[data-id="episode:0:2"]')), true);
  await open('length');
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent.includes('Over 60 min')).click());
  await until('the long special only', async () => (await tv.text()).includes('Making of the sea') && !(await tv.text()).includes('Behind the scenes'));
  // Specials can still be chosen in the season menu.
  await open('season:0');
  await until('the specials season', async () => (await tv.text()).includes('Making of the sea'));
  assert.equal(await tv.page.evaluate(() => document.querySelectorAll('section.specials').length), 0, 'Specials are not repeated when chosen');
  // Back to the library.
  for (let press = 0; press < 2; press += 1) await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  // "Go to show" is in the episode's menu from Continue Watching, above TorBox.
  const menu = await hold('continue:torrent:8:4');
  assert.deepEqual(menu.slice(0, 4), ['Play from the beginning', 'Remove from Library', 'Go to show', 'TorBox']);
  await tv.key('Escape');
  await tv.page.evaluate(() => document.querySelector('[data-id="continue:torrent:8:4"]').focus());
  await hold('continue:torrent:8:4');
  await tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === 'Go to show').click());
  await until('the page of the show from Continue Watching', async () => (await tv.text()).includes('Sea Life') && (await tv.text()).includes('Season 2'));
  await open('season:2');
  await until('the second season', async () => (await tv.text()).includes('High tide'));
  await tv.key('Escape');
  await until('the library at the end', async () => (await tv.text()).includes('Recently added'));
  // Holding an episode inside the show does not offer Go to show.
  await open('show:show:7');
  await open('season:2');
  await until('the show page', async () => /High tide/.test(await tv.text()));
  const inside = await hold('episode:2:1');
  assert.ok(!inside.includes('Go to show'));
  await tv.key('Escape');
  await tv.key('Escape');
  await until('the library at the very end', async () => (await tv.text()).includes('Recently added'));
});

test('Refresh asks the paired devices to refresh the library, and fetches Explore again', async () => {
  const open = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  await tv.page.evaluate(() => document.querySelector('[data-id="refresh"]').focus());
  assert.equal(await focused(), 'refresh');
  ipad.received.length = 0;
  await open('refresh');
  // The TV asks the paired iPad or iPhone to refresh its library and Trakt history.
  await until('the refresh request', () => ipad.received.some((message) => message.type === 'refresh'));
  assert.deepEqual(ipad.received.find((message) => message.type === 'refresh').body, {}, 'nothing else is asked of the device');
  assert.ok((await tv.text()).includes('Recently added'), 'the library stays on the screen');
  assert.doesNotMatch(await tv.text(), /Connect your iPad or iPhone/);

  // A Refresh on Explore throws away the lists it has and asks The Movie Database again.
  await open('explore');
  await until('the Explore lists', async () => (await tv.text()).includes('Popular 100'));
  movies.asked.length = 0;
  await open('refresh');
  await until('the Explore lists to be asked again', () => movies.asked.some((path) => path.startsWith('/3/trending/movie/week')), 15000);
  await until('the Explore lists again', async () => (await tv.text()).includes('Popular 100'));

  // Without any connected device, a Refresh fetches Explore too and says to connect one.
  ipad.close();
  await until('the iPad to close', () => ipad.closed);
  await until('the device to be gone', async () => (await tv.call('refresh')).devices === 0, 15000);
  movies.asked.length = 0;
  await open('refresh');
  await until('the message to connect', async () => (await tv.text()).includes('Connect your iPad or iPhone to refresh the library.'));
  await until('the Explore lists to be asked again', () => movies.asked.some((path) => path.startsWith('/3/trending/movie/week')), 15000);
  assert.equal(ipad.closed, true, 'the device is not connected');

  // Back on and connected, the message goes away and the next tests have their device.
  await ipad.connect();
  await ipad.hello();
  await open('refresh');
  await until('the message to go', async () => !(await tv.text()).includes('Connect your iPad or iPhone'));
  await open('library');
  await until('the library again', async () => (await tv.text()).includes('Recently added'));
});

test('streams show their languages and a subtitle mark when Torrentio knows them', async () => {
  await tv.page.evaluate(() => document.querySelector('[data-id="settings"]').click());
  await tv.page.evaluate(() => document.querySelector('[data-id="addons"]').click());
  await until('the addons page', async () => (await tv.text()).includes('Sample Addon'));
  await tv.key('Escape');
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  await tv.page.evaluate(() => document.querySelector('[data-id="search"]').click());
  await tv.page.keyboard.type('matrix');
  await until('the result', async () => (await tv.text()).includes('Sample Matrix'));
  await tv.page.evaluate(() => document.querySelector('[data-id="found:movie:603"]').click());
  await until('the page of the movie', async () => (await tv.text()).includes('Sample Matrix') && (await tv.text()).includes('Play'));
  addon.streams.tt0133093 = [
    {
      name: 'Torrentio\n4k HDR',
      title: 'Sample Matrix 1999 2160p HDR\n👤 120 💾 18 GB\n🇬🇧 / 🇷🇺 / 🇮🇹 / 🇫🇷',
      infoHash: '61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9',
      behaviorHints: { filename: 'Sample.Matrix.2160p.mkv', videoHash: 'abc123' },
    },
    {
      name: 'Torrentio\n1080p',
      title: 'Sample Matrix 1999 1080p\n👤 20 💾 3 GB',
      infoHash: '03dd34fea0ff15a451c1723062a901aa3a0ad458',
      behaviorHints: { filename: 'Sample.Matrix.1080p.mkv' },
    },
  ];
  await tv.page.evaluate(() => document.querySelector('[data-id="addon-play"]').click());
  await until('the streams', async () => (await tv.text()).includes('Sample Matrix 1999 2160p HDR'));
  const first = await tv.page.evaluate(() => {
    const node = document.querySelector('[data-id="stream:0"]');
    return { peer: node?.querySelector('.peers')?.textContent, languages: node?.querySelector('.languages')?.textContent, subs: !!node?.querySelector('.facts .icon') };
  });
  assert.deepEqual(first, { peer: '👤 120', languages: '🇬🇧 🇷🇺 🇮🇹 +1', subs: true });
  const second = await tv.page.evaluate(() => {
    const node = document.querySelector('[data-id="stream:1"]');
    return { languages: node?.querySelector('.languages')?.textContent, subs: !!node?.querySelector('.facts .icon') };
  });
  assert.deepEqual(second, { languages: undefined, subs: false });
  await tv.key('Escape');
  await until('the page of the movie again', async () => (await tv.text()).includes('Sample Matrix') && !(await tv.text()).includes('Not in TorBox'));
  await tv.key('Escape');
  await until('the search', async () => (await tv.text()).includes('Search'));
  await tv.key('Escape');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('the credits of an episode with no next one say Skip credits, and Next episode takes the next one from the addons', async () => {
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  // The last episode The Movie Database lists for the show: its credits stay and say Skip credits.
  skips.reply = { credits: [{ start_ms: 240000, end_ms: 300000 }] };
  ipad.send('handoff', video({
    file: 'torrent:103:1', position: 245, next: [],
    source: { id: 'show:7', name: 'Sea Life', kind: 'show', season: 3, episode: 1, provider: 'Sample Addon' },
  }));
  await until('the credits of the last episode', async () => (await tv.text()).includes('Skip credits'), 15000);
  assert.doesNotMatch(await tv.text(), /Next episode/);
  await tv.key('Escape');
  assert.equal(await focused(), 'offer', 'the button has the focus without the panel');
  const alone = await tv.page.evaluate(() => Array.from(document.querySelectorAll('#stage button'), (node) => node.dataset.id));
  assert.deepEqual(alone, ['offer'], 'only the skip button is left without the panel');
  ipad.received.length = 0;
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // An episode that came from an addon: the next episode is not in TorBox, so the addon is asked, and the stream
  // of the addon that is playing now is taken at once, with the chosen audio track and subtitles carried on.
  addon.streams['tt0000009:1:2'] = [{
    name: 'Sample Addon\n1080p', title: 'Sea Shore 1080p\n👤 20 💾 3 GB',
    infoHash: '03dd34fea0ff15a451c1723062a901aa3a0ad458', fileIdx: 1,
    behaviorHints: { filename: 'Sea.Shore.S01E02.mkv' },
  }];
  box.added.length = 0;
  ipad.send('handoff', video({
    file: 'torrent:104:1', position: 245, next: [], audio: 1, subtitle: 'text:0',
    source: { id: 'show:9', name: 'Sea Shore', kind: 'show', season: 1, episode: 1, provider: 'Sample Addon' },
  }));
  await until('the next episode button', async () => (await tv.text()).includes('Next episode'), 15000);
  await tv.key('Escape');
  assert.equal(await focused(), 'offer');
  await tv.key('Enter');
  await until('the next episode to be known', () => addon.asked.includes('/stream/series/tt0000009:1:2.json'));
  const next = await ipad.next('state', (body) => body.status === 'playing' && /^torrent:\d+:1$/.test(body.file) && body.file !== 'torrent:104:1', 25000);
  assert.equal(next.title, 'Sea Shore, S1 E2');
  assert.equal(next.audio, 1, 'the chosen audio track carries on');
  assert.equal(next.subtitle, 'text:0', 'the chosen subtitles carry on');
  assert.equal(box.added.length, 1, 'the stream came from the addon');
  assert.equal(box.added[0].cachedOnly, false);
  skips.reply = null;
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('a next episode that is not in TorBox comes from the addon its show came from last', async () => {
  // Another episode than before, so that TorBox does not have its torrent yet.
  addon.streams['tt0000009:1:3'] = [
    { name: 'Other\n2160p', title: 'Sea Shore 2160p\n👤 90 💾 9 GB', infoHash: '13dd34fea0ff15a451c1723062a901aa3a0ad459', behaviorHints: { filename: 'Sea.Shore.S01E03.mkv' } },
  ];
  ipad.send('upnext', { read: Date.now(), hidden: {}, episodes: [{ show: 9, name: 'Sea Shore', season: 1, episode: 3, time: Date.now() }] });
  await until('the card', () => tv.page.evaluate(() => !!document.querySelector('[data-id="next:9"]')));
  box.added.length = 0;
  ipad.received.length = 0;
  await tv.page.evaluate(() => document.querySelector('[data-id="next:9"]').click());
  const next = await ipad.next('state', (body) => body.status === 'playing', 25000);
  assert.equal(next.title, 'Sea Shore, S1 E3');
  assert.equal(box.added.length, 1, 'the stream was taken without choosing');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await sleep(5);
  ipad.send('upnext', { read: Date.now(), hidden: {} });
  await until('the card to go', () => tv.page.evaluate(() => !document.querySelector('[data-id="next:9"]')));
});

test('Next episode shows without skip times when there is a later episode, and not on the last one', async () => {
  const focused = () => tv.page.evaluate(() => document.activeElement.dataset.id);
  // No skip times found; The Movie Database lists a later episode.
  skips.reply = null;
  ipad.send('handoff', video({
    file: 'torrent:103:1', position: 10, next: [], audio: 1, subtitle: 'text:0',
    source: { id: 'show:9', name: 'Sea Shore', kind: 'show', season: 1, episode: 1, provider: 'Sample Addon' },
  }));
  // The panel is open at the start: Next episode is above the controls.
  await until('the next episode button', () => tv.page.evaluate(() => !!document.querySelector('.offer.above[data-id="offer"]')), 15000);
  assert.match(await tv.text(), /Next episode/);
  // With the panel closed the button hides with the rest of the controls.
  await tv.key('Escape');
  assert.equal(await tv.page.evaluate(() => !!document.querySelector('[data-id="offer"]')), false, 'hidden without the panel');
  // Opening the panel brings it back, and Up reaches it.
  await tv.key('ArrowUp');
  await tv.key('ArrowUp');
  assert.equal(await focused(), 'offer');
  // Pressing it plays the next episode from TorBox, carrying the tracks.
  ipad.received.length = 0;
  await tv.key('Enter');
  const { records } = await ipad.next('positions', (body) => body.records[0].file === 'torrent:103:1' && body.records[0].watched);
  assert.ok(records[0].position < 270, 'watched when the next episode is chosen early');
  const state = await ipad.next('state', (body) => body.file !== 'torrent:103:1' && playing(body), 20000);
  assert.equal(state.title, 'Sea Shore, S1 E2');
  assert.equal(state.audio, 1, 'the chosen audio track carries on');
  assert.equal(state.subtitle, 'text:0', 'the chosen subtitles carry on');
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');

  // The last episode The Movie Database lists: no Next episode button without skip times.
  ipad.send('handoff', video({
    file: 'torrent:105:1', position: 10, next: [],
    source: { id: 'show:7', name: 'Sea Life', kind: 'show', season: 3, episode: 1, provider: 'Sample Addon' },
  }));
  await ipad.next('state', (body) => body.file === 'torrent:105:1' && playing(body), 15000);
  await sleep(1500);
  assert.doesNotMatch(await tv.text(), /Next episode/);
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('a mark by hand on the TV adds a play to Trakt at the current time, and an unwatch adds none', async () => {
  await until('the library', async () => (await tv.text()).includes('Recently added'));
  const hold = async (id) => {
    await tv.page.evaluate((id) => document.querySelector(`[data-id="${id}"]`).focus(), id);
    await tv.page.keyboard.down('Enter');
    await tv.page.keyboard.down('Enter');
    await until('the menu', () => tv.page.evaluate(() => document.querySelector('.choice')));
    await tv.page.keyboard.up('Enter');
    return tv.page.evaluate(() => Array.from(document.querySelectorAll('.choice button'), (node) => node.textContent));
  };
  const press = (name) => tv.page.evaluate((name) => Array.from(document.querySelectorAll('.choice button')).find((node) => node.textContent === name).click(), name);
  ipad.received.length = 0;
  const menu = await hold('movie:movie:10');
  assert.ok(menu.includes('Mark as watched'), menu.join(', '));
  const before = trakt.plays.length;
  await press('Mark as watched');
  const { records } = await ipad.next('positions', (body) => body.records.some((record) => record.file === 'usenet:9:10'));
  const record = records.find((row) => row.file === 'usenet:9:10');
  assert.equal(record.watched, true);
  assert.equal(record.marked, true);
  await until('the Trakt play', () => trakt.plays.some(({ movie }) => movie?.ids.tmdb === 10), 15000);
  const play = trakt.plays.find(({ movie }) => movie?.ids.tmdb === 10);
  assert.ok(Math.abs(Date.parse(play.watched_at) - Date.now()) < 15000, `a play at the current time: ${play.watched_at}`);
  assert.equal(trakt.plays.length, before + 1);
  // Marking it as unwatched adds no play.
  await hold('movie:movie:10');
  await press('Mark as unwatched');
  await until('the mark to go', () => tv.page.evaluate(() => !document.querySelector('[data-id="movie:movie:10"] .watched')));
  await sleep(2500);
  assert.equal(trakt.plays.length, before + 1);
  await tv.key('Escape');
  await until('the library without the menu', () => tv.page.evaluate(() => !document.querySelector('.choice')));
});

test('English subtitles are found online, lined up with the video, and can be moved', async () => {
  const cue = () => tv.page.evaluate(() => document.getElementById('cue').textContent);
  const listed = (file, movieReleaseName, lang = 'eng') => ({ lang, url: `http://localhost/file/${file}`, movieReleaseName });
  // The sample's own subtitles start at 1, 11, 21 and so on. These are 3 seconds late, and for another title.
  subtitles.files[31] = Array.from({ length: 30 }, (_, index) => index * 10 + 4);
  subtitles.files[32] = Array.from({ length: 40 }, (_, index) => index * 7.3 + Math.sin(index) * 3 + 5);
  subtitles.listed = [listed(33, 'Sample.Matrix', 'fre'), listed(32, 'Sample.Matrix.1999.BluRay-SAMPLE'), listed(31, 'Other.Release')];
  const source = { id: 'movie:603', name: 'Sample Matrix', kind: 'movie' };
  ipad.received.length = 0;
  ipad.send('handoff', video({ file: 'torrent:60:1', position: 100, subtitle: 'web:auto', source, srt: [], tracks: { audio: [], text: [] } }));
  const found = await ipad.next('state', (body) => playing(body) && /^web:\d/.test(body.subtitle), 15000);
  assert.match(found.subtitle, /^web:31:-30\d\d:1$|^web:31:-29\d\d:1$/);
  assert.ok(subtitles.asked.includes('/subtitles/movie/tt0133093.json'));
  assert.ok(!subtitles.asked.some((path) => path.endsWith('/33')), 'other languages are not downloaded');
  ipad.send('control', { action: 'pause' });
  await ipad.next('state', (body) => body.status === 'paused');
  ipad.send('control', { action: 'seek', value: 111.5 });
  await until('the words at their place in the video', async () => (await cue()) === 'Words 11');
  // Moved a second and a half later, they are not there yet.
  ipad.send('control', { action: 'subtitle', value: found.subtitle.replace(/:-(\d+):/, (_, shift) => `:${1500 - shift}:`) });
  await until('no words', async () => (await cue()) === '');
  // The menu names the subtitle, and moves it without closing.
  await tv.key('ArrowUp');
  await tv.page.evaluate(() => document.querySelector('[data-id="subtitles"]').click());
  assert.ok((await tv.text()).includes('English, synced, Other.Release'), await tv.text());
  for (let step = 0; step < 6; step += 1) await tv.page.evaluate(() => document.querySelector('[data-id="subtitles-earlier"]').click());
  await until('the words again', async () => (await cue()) === 'Words 11');
  assert.ok(await tv.page.evaluate(() => !!document.querySelector('.menu')));
  // It is on again when the TV starts the video by itself.
  const { subtitle } = await ipad.next('state', (body) => body.subtitle === found.subtitle);
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  const { handoff } = await tv.call('open', { file: 'torrent:60:1' });
  assert.equal(handoff.subtitle, subtitle);
  // None that fit and none at all are said, and the video plays on.
  subtitles.listed = [];
  ipad.send('handoff', video({ file: 'torrent:60:2', subtitle: 'web:auto', source, srt: [] }));
  await ipad.next('state', (body) => playing(body) && body.file === 'torrent:60:2' && body.subtitle === 'off', 15000);
  await until('the message', async () => (await tv.text()).includes('No English subtitles were found.'));
  subtitles.down = true;
  ipad.send('control', { action: 'subtitle', value: 'web:auto' });
  await until('the message', async () => (await tv.text()).includes('could not be loaded'));
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  await until('the library', async () => (await tv.text()).includes('Recently added'));
});

test('a live channel plays without a position, and is not remembered', async () => {
  const channel = (name) => video({ file: `twitch:${name}`, link: '', title: name, folder: 'Twitch', position: 0, duration: 0, srt: [], next: [], tracks: { audio: [], text: [] } });
  ipad.send('handoff', channel('sample_channel'));
  await ipad.next('started', (body) => body.file === 'twitch:sample_channel');
  const state = await ipad.next('state', (body) => playing(body) && body.file === 'twitch:sample_channel');
  assert.deepEqual([state.position, state.duration], [0, 0]);
  // Nothing about the person goes to Twitch.
  assert.equal(twitch.asked[0].headers.authorization, undefined);
  await until('the panel', () => tv.page.evaluate(() => !!document.querySelector('[data-id="live"]')));
  assert.equal(await tv.page.evaluate(() => !!document.querySelector('[data-id="scrub"]')), false);
  ipad.send('control', { action: 'seek', value: 100 });
  ipad.send('control', { action: 'pause' });
  await ipad.next('state', (body) => body.status === 'paused');
  const starts = twitch.asked.length;
  ipad.send('control', { action: 'live' });
  await ipad.next('state', (body) => body.status === 'loading');
  await ipad.next('state', playing);
  assert.equal(twitch.asked.length, starts + 1);

  // The quality starts as the TV's own choice, and another one starts the channel again.
  const names = ['Auto', '1080p60', '480p', 'Audio only'];
  const source = () => tv.page.evaluate(() => window.lastSource);
  assert.deepEqual((await ipad.next('state', playing)).quality, { names, now: 'Auto' });
  ipad.send('control', { action: 'quality', value: '480p' });
  assert.deepEqual((await ipad.next('state', (body) => playing(body) && body.quality.now === '480p')).quality, { names, now: '480p' });
  assert.match(await source(), /480\.m3u8$/);
  ipad.send('control', { action: 'quality', value: '144p' });
  // It is kept for the next channel.
  ipad.send('handoff', channel('sample_channel'));
  await ipad.next('started', (body) => body.file === 'twitch:sample_channel');
  assert.match(await source(), /480\.m3u8$/);
  // A quality that the TV cannot play makes way for its own choice.
  for (let tries = 0; tries < 3; tries += 1) {
    const before = await source();
    await tv.page.evaluate(() => (document.querySelector('video source') ?? document.querySelector('video')).dispatchEvent(new Event('error')));
    await sleep(700);
    if (!/480/.test(before)) break;
  }
  await ipad.next('state', (body) => playing(body) && body.quality.now === 'Auto');
  assert.doesNotMatch(await source(), /480\.m3u8$/);
  ipad.send('control', { action: 'quality', value: 'Auto' });
  await sleep(5500);
  ipad.send('control', { action: 'stop' });
  await ipad.next('state', (body) => body.status === 'idle');
  assert.ok(!(await tv.call('watched')).watched['twitch:sample_channel']);
  assert.ok(!JSON.stringify(ipad.received.filter(({ type }) => type === 'positions')).includes('twitch:'));

  for (const name of ['sleeping_channel', 'nobody']) {
    ipad.send('handoff', channel(name));
    const failed = await ipad.next('failed');
    assert.deepEqual(failed, { file: `twitch:${name}`, reason: 'offline' });
  }
});

test('a renamed TV shows its new name, and forgetting the last device clears the key', async () => {
  ipad.send('tv.rename', { tvName: 'Bedroom TV' });
  await until('the new name', async () => (await tv.text()).includes('Bedroom TV'));
  await iphone.connect();
  await iphone.hello();
  ipad.send('device.forget');
  await until('the connection to close', () => ipad.closed);
  await ipad.connect();
  assert.equal((await ipad.hello()).body.code, 'notPaired');
  assert.equal((await iphone.hello()).body.hasKey, true, 'another device still uses the key');
  // The last one is unlinked on the TV itself, which asks first.
  const press = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id^="${name}"]`).click(), id);
  await press('settings');
  await until('only the iPhone', () => tv.page.evaluate(() => document.querySelectorAll('[data-id^="device:"]').length === 1));
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/settings.png` });
  await press('device:');
  await until('the question', async () => (await tv.text()).includes('No other device is linked'));
  if (process.env.SHOTS) await tv.page.screenshot({ path: `${process.env.SHOTS}/unlink.png` });
  await tv.key('ArrowUp');
  await tv.key('Enter');
  await until('the key to be cleared', () => !readFileSync(tv.database, 'utf8').includes('sample-box-pass'));
  await until('Trakt to be signed out', () => trakt.asked.includes('POST /oauth/revoke') && !readFileSync(tv.database, 'utf8').includes('sample-client'));
  await until('the library to be cleared', () => !readFileSync(tv.database, 'utf8').includes('sample-movie-pass'));
  assert.deepEqual((await tv.call('local')).entries, [], 'the local library is cleared');
  assert.equal((await tv.call('local')).source, 'local');
  await until('the addons to be cleared', () => !readFileSync(tv.database, 'utf8').includes(`localhost:${addon.port}`));
});

test('nothing went wrong in the app, and the log holds no private details', async () => {
  assert.deepEqual(tv.errors, []);
  const log = JSON.stringify((await tv.call('log')).events);
  assert.ok(!/sample-box-pass|sample-movie-pass|sample-client|access-|refresh-|http|holiday|sea life|localhost|sample addon|matrix/i.test(log), log);
});
