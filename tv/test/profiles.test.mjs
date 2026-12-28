// Profiles: two people's history, libraries and sign-ins on one TV never mix, and nothing that was on the TV before is lost.
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { after, before, test } from 'node:test';
import { Remote, SimulatedTV, sleep, startMovieDatabase, startSkips, startSubtitles, startTorBox, startTrakt, startTwitch, until, video } from './helpers/tv.mjs';

const tv = new SimulatedTV();
const luke = new Remote('luke', 'First iPhone');
const second = new Remote('second', 'Second iPhone');
const third = new Remote('third', 'Third iPad');
let servers;
let trakt;

before(async () => {
  trakt = startTrakt();
  servers = [startTorBox(), startMovieDatabase(), startSkips(), startSubtitles(), startTwitch(), trakt];
  await tv.startService();
  await tv.openApp();
  await until('the first screen', async () => (await tv.text()).includes('Ready to play'));
});

after(async () => {
  await tv.stop();
  for (const { server } of servers) {
    server.closeAllConnections();
    server.close();
  }
});

const rows = () => Object.values(JSON.parse(readFileSync(tv.database, 'utf8')));
const row = (name) => {
  const found = rows().find((one) => one.name === name);
  return found && JSON.parse(found.value);
};
const record = (file, extra = {}) => ({ file, title: `Title ${file}`, folder: '', position: 90, duration: 300, watched: false, changed: Date.now() - 1000, device: 'x', ...extra });
const entry = (id, name) => ({ id, name, changed: Date.now() - 1000 });
const title = (id, name, file) => ({ id, kind: 'movie', name, added: 1, files: [{ file, title: name, name: `${name}.mkv`, detail: '', folder: '' }] });
const files = (body) => body.records.map(({ file }) => file).sort();
const press = (id) => tv.page.evaluate((name) => document.querySelector(`[data-id="${name}"]`).click(), id);
/** Connects again, as after a restart of the app. */
async function connect(remote, extra) {
  if (remote.socket && !remote.closed) remote.close();
  remote.received.length = 0;
  await remote.connect();
  return (await remote.hello(extra)).body;
}
/** Everything that a device is sent while `work` runs, and a moment after. */
async function heard(remote, work) {
  remote.received.length = 0;
  await work();
  await sleep(700);
  return remote.received.slice();
}

test('a TV from before there were profiles keeps everything, in the same rows', async () => {
  await luke.connect();
  const { body } = await luke.pair(tv);
  assert.equal(body.profiles.length, 1, 'with one profile there is nothing to choose');
  assert.equal(body.profile.id, '1');
  await luke.hello();
  luke.send('key.set', { torboxKey: 'sample-box-pass' });
  luke.send('positions', { records: [record('torrent:1:2')] });
  luke.send('local', { entries: [entry('movie:11', 'First movie')] });
  luke.send('trakt.set', { clientId: 'sample-client', access: 'access-1', refresh: 'refresh-1', expiresIn: 604800 });
  luke.send('library', { version: 'one', part: 0, parts: 1, movieKey: 'first-movie-pass', titles: [title('movie:11', 'First movie', 'torrent:1:2')] });
  luke.send('online.set', { youTube: true, changed: 5 });
  luke.send('stremio.set', { addons: [{ address: 'https://first.example', name: 'First addon' }] });
  await until('everything to be saved', () => row('trakt')?.account && row('library:info')?.version === 'one' && row('online') && row('config').stremio.length);
  // Takes out what this version added, which leaves the database of the version before.
  await tv.closeApp();
  await tv.stopService();
  const all = JSON.parse(readFileSync(tv.database, 'utf8'));
  for (const one of Object.values(all)) {
    if (one.name !== 'config') continue;
    const config = JSON.parse(one.value);
    delete config.profiles;
    delete config.active;
    for (const device of config.devices) delete device.profile;
    one.value = JSON.stringify(config);
  }
  writeFileSync(tv.database, JSON.stringify(all));
  const names = rows().map(({ name }) => name).sort();
  await tv.startService();
  await tv.openApp();
  await until('the library', async () => (await tv.text()).includes('First movie'));
  assert.ok(!(await tv.text()).includes('Who is watching'), 'one profile is never asked for');
  const welcome = await connect(luke);
  assert.equal(welcome.hasKey, true);
  assert.equal(welcome.library, 'one');
  assert.equal(welcome.trakt, true);
  assert.equal(welcome.stremio.length, 1);
  assert.equal(welcome.profile.id, '1');
  assert.match(welcome.group, /^[0-9a-f]{64}$/);
  assert.deepEqual(files(await luke.next('positions')), ['torrent:1:2']);
  assert.deepEqual((await luke.next('local')).entries.map(({ id }) => id), ['movie:11']);
  assert.deepEqual(rows().map(({ name }) => name).sort(), names, 'no row was moved, added or removed');
});

test('a second profile starts empty, and the first one is untouched', async () => {
  await press('who');
  await until('the page', async () => (await tv.text()).includes('Each profile has its own'));
  await press('add');
  await tv.page.keyboard.type('Second');
  await tv.key('Enter');
  await until('the new profile', async () => (await tv.text()).includes('No iPhone or iPad is linked to Second'));
  assert.ok(!(await tv.text()).includes('First movie'));
  assert.deepEqual((await tv.call('watched')).watched, {});
  assert.deepEqual((await tv.call('local')).entries, []);
  assert.deepEqual((await tv.call('addons')).addons, []);
  assert.equal((await tv.call('library')).total, 0);
  assert.equal(row('config').torboxKey, 'sample-box-pass');
  assert.equal(row('position:torrent:1:2').position, 90);
});

test('a new device chooses its profile before anything is shared', async () => {
  await second.connect();
  const { body } = await second.pair(tv);
  assert.equal(body.profile, undefined);
  assert.equal(body.group, undefined);
  assert.deepEqual(body.profiles.map(({ name }) => name), ['Profile 1', 'Second']);
  const got = await heard(second, async () => {
    await second.hello();
    // An app that does not wait changes nothing.
    second.send('positions', { records: [record('torrent:6:6')] });
    second.send('key.set', { torboxKey: 'wrong-pass' });
    second.send('local', { entries: [entry('movie:66', 'Lost')] });
    second.send('trakt.set', { clientId: 'x', access: 'y', refresh: 'z' });
    second.send('control', { action: 'stop' });
    assert.equal((await second.reply('handoff', video())).body.reason, 'noProfile');
  });
  assert.ok(!got.some(({ type }) => ['positions', 'local', 'upnext'].includes(type)), 'nothing of anyone is sent');
  assert.ok(!/torrent:6:6|wrong-pass|movie:66/.test(readFileSync(tv.database, 'utf8')));
  const { id } = body.profiles[1];
  const done = await second.reply('profile.set', { id });
  assert.equal(done.type, 'profile.done');
  assert.equal(done.body.profile.name, 'Second');
  await until('the connection to close', () => second.closed);
  const welcome = await connect(second);
  assert.equal(welcome.profile.id, id);
  assert.equal(welcome.hasKey, false, 'the key of the first profile is not used');
  assert.equal(welcome.trakt, false);
  assert.equal(welcome.library, '');
  assert.deepEqual(welcome.stremio, []);
  assert.deepEqual((await second.next('positions')).records, []);
});

test('nothing of one profile reaches the other', async () => {
  await connect(luke);
  await connect(second);
  luke.received.length = 0;
  const forSecond = await heard(second, async () => {
    luke.send('positions', { records: [record('torrent:1:3')] });
    luke.send('local', { entries: [entry('movie:12', 'Only first')] });
    luke.send('upnext', { read: Date.now(), hidden: {}, episodes: [{ show: 5, name: 'First show', season: 1, episode: 2, time: 5 }] });
    luke.send('look.set', { accent: '#112233', onAccent: '#FFFFFF', picture: '', art: true, changed: 50 });
    luke.send('library', { version: 'two', part: 0, parts: 1, movieKey: 'first-movie-pass', titles: [title('movie:11', 'First movie', 'torrent:1:2')] });
  });
  assert.deepEqual(forSecond.map(({ type }) => type), [], 'the second device hears nothing');
  const forFirst = await heard(luke, async () => {
    second.send('key.set', { torboxKey: 'sample-box-pass' });
    // The same file, with another place.
    second.send('positions', { records: [record('torrent:1:2', { position: 200 }), record('torrent:2:2')] });
    second.send('local', { entries: [entry('movie:21', 'Second movie')] });
    second.send('online.set', { youTube: false, changed: 60 });
    second.send('library', { version: 'three', part: 0, parts: 1, movieKey: 'second-movie-pass', titles: [title('movie:21', 'Second movie', 'torrent:2:2')] });
  });
  assert.deepEqual(forFirst.map(({ type }) => type), [], 'the first device hears nothing');
  await until('the second library on the screen', async () => (await tv.text()).includes('Second movie'));
  assert.ok(!/First movie|Only first|First show/.test(await tv.text()));
  assert.notEqual(await tv.page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()), '#112233', 'the look of the first profile stays away');
  assert.equal(row('position:torrent:1:2').position, 90);
  assert.equal(row('online').youTube, true);
  const one = await connect(luke);
  assert.equal(one.library, 'two');
  assert.deepEqual(files(await luke.next('positions')), ['torrent:1:2', 'torrent:1:3']);
  assert.deepEqual((await luke.next('local')).entries.map(({ id }) => id).sort(), ['movie:11', 'movie:12']);
  const two = await connect(second);
  assert.equal(two.library, 'three');
  assert.deepEqual(files(await second.next('positions')), ['torrent:1:2', 'torrent:2:2']);
  assert.deepEqual((await second.next('local')).entries.map(({ id }) => id), ['movie:21']);
  assert.notEqual(one.group, two.group);
});

test('handing over changes the TV to the profile of the device, and only that device hears what plays', async () => {
  await tv.page.evaluate(() => document.querySelector('[data-id="who"]').focus());
  luke.received.length = 0;
  second.received.length = 0;
  luke.send('handoff', video({ file: 'torrent:1:2', title: 'Private title', position: 100 }));
  await luke.next('started');
  await luke.next('state', (body) => body.status === 'playing' && body.title === 'Private title' && body.position > 101);
  const other = await second.next('state', (body) => body.busy);
  assert.equal(other.busy, 'Profile 1');
  assert.equal(other.status, 'idle');
  await sleep(1500);
  assert.ok(!JSON.stringify(second.received).includes('Private title'));
  assert.ok(!second.received.some(({ type }) => type === 'positions' || type === 'started'));
  assert.ok(second.received.filter(({ type }) => type === 'state').length < 2, 'it is told once');
  // The remote of another profile does nothing.
  for (const action of ['pause', 'stop']) second.send('control', { action });
  await sleep(500);
  assert.equal((await tv.video()).paused, false);
  assert.equal((await connect(second)).state.busy, 'Profile 1');
});

test('another profile\'s video is only replaced after asking, and no place ends up with the wrong person', async () => {
  const before = row(rows().map(({ name }) => name).find((name) => name.startsWith('p:') && name.endsWith('position:torrent:1:2')));
  assert.equal(before.position, 200);
  assert.equal((await second.reply('handoff', video({ file: 'torrent:1:2', position: 20 }))).body.reason, 'busy');
  assert.equal((await tv.video()).paused, false, 'the video plays on');
  luke.received.length = 0;
  second.received.length = 0;
  // The same file, so that a late report about the first video looks like one about the second.
  second.send('handoff', video({ file: 'torrent:1:2', title: 'Second title', position: 20, replaces: true }));
  const from = Date.now();
  await second.next('started');
  await second.next('state', (body) => body.status === 'playing' && body.position > 21);
  assert.ok(!second.received.some(({ type, body }) => type === 'state' && body.position > 90), 'no state of the first video');
  const places = second.received.concat().filter(({ type }) => type === 'positions').flatMap(({ body }) => body.records);
  assert.ok(places.every(({ position }) => position < 60), JSON.stringify(places));
  await luke.next('state', (body) => body.busy === 'Second');
  assert.ok(!JSON.stringify(luke.received).includes('Second title'));
  second.send('control', { action: 'stop' });
  await second.next('state', (body) => body.status === 'idle');
  const first = row('position:torrent:1:2');
  assert.ok(first.position > 100 && first.position < 140, `the first place is ${first.position}`);
  assert.ok(first.changed <= from + 500, 'the first place was saved when the profile changed');
  const mine = row(rows().map(({ name }) => name).find((name) => name.startsWith('p:') && name.endsWith('position:torrent:1:2')));
  assert.ok(mine.position >= 20 && mine.position < 60, `the second place is ${mine.position}`);
  await luke.next('state', (body) => !body.busy);
});

test('Trakt hears only about the profile that is signed in to it', async () => {
  // Trakt is told that the video of the first profile stopped, also after the change to the other profile.
  await until('the pause', () => trakt.showing === null, 15000);
  const asked = trakt.asked.length;
  const plays = trakt.plays.length;
  second.send('handoff', video({ file: 'torrent:2:2', title: 'Second movie', position: 280 }));
  await second.next('state', (body) => body.status === 'playing' && body.position > 282);
  await tv.call('mark', { files: [{ file: 'torrent:2:2', title: 'Second movie', folder: '' }], watched: true });
  await sleep(5000);
  second.send('control', { action: 'stop' });
  await sleep(2500);
  assert.equal(trakt.plays.length, plays);
  assert.equal(trakt.asked.length, asked, trakt.asked.slice(asked).join(', '));
  luke.send('handoff', video({ file: 'torrent:1:2', title: 'First movie', position: 100 }));
  await until('the start', () => trakt.showing?.movie?.ids.tmdb === 11, 15000);
  luke.send('control', { action: 'stop' });
  await luke.next('state', (body) => body.status === 'idle');
});

test('what the app asked for the old profile is refused after a change', async () => {
  const reply = await tv.call('mark', { files: [{ file: 'torrent:77:9', title: 'x', folder: '' }], watched: true, profile: 'other' });
  assert.equal(reply.returnValue, false);
  assert.ok(!readFileSync(tv.database, 'utf8').includes('torrent:77:9'));
});

test('with two profiles a fresh start asks who is watching, and coming back does not', async () => {
  await tv.closeApp();
  await tv.stopService();
  await tv.startService();
  await tv.openApp();
  await until('the question', async () => (await tv.text()).includes('Who is watching?'));
  assert.equal(await tv.page.evaluate(() => document.activeElement.innerText.includes('Profile 1')), true, 'the last profile comes first');
  await tv.key('ArrowRight');
  await tv.key('Enter');
  await until('the second library', async () => (await tv.text()).includes('Second movie'));
  assert.ok(!(await tv.text()).includes('First movie'));
  await tv.page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await sleep(300);
  assert.ok(!(await tv.text()).includes('Who is watching?'));
});

test('AirTV opened by an iPhone that hands over does not ask', async () => {
  await tv.closeApp();
  await tv.openApp({ handover: true });
  await until('the library', async () => (await tv.text()).includes('Second movie'));
  assert.ok(!(await tv.text()).includes('Who is watching?'));
  await connect(luke);
  luke.send('handoff', video({ file: 'torrent:1:2', title: 'First movie' }));
  await luke.next('started');
  luke.send('control', { action: 'stop' });
  await until('the first library', async () => (await tv.text()).includes('First movie') && !(await tv.text()).includes('Second movie'));
});

test('a device can move to another profile, and the devices left behind get a new key', async () => {
  await third.connect();
  const { body } = await third.pair(tv);
  third.send('profile.set', { id: '1' });
  await until('the connection to close', () => third.closed);
  const shared = (await connect(third)).group;
  assert.equal((await connect(luke)).group, shared, 'both have the key of the profile');
  luke.received.length = 0;
  third.received.length = 0;
  third.send('positions', { records: [record('torrent:3:3')] });
  assert.deepEqual(files(await luke.next('positions')), ['torrent:3:3'], 'they share their history');
  const made = await third.reply('profile.set', { name: '  Third   one ' });
  assert.equal(made.body.profile.name, 'Third one');
  const news = await luke.next('profiles', ({ group }) => group !== shared);
  assert.equal(news.profile.id, '1');
  assert.equal(news.profiles.length, 3);
  await until('the connection to close', () => third.closed);
  const moved = await connect(third);
  assert.notEqual(moved.group, shared);
  assert.notEqual(moved.group, news.group);
  assert.deepEqual((await third.next('positions')).records, []);
  assert.equal((await connect(luke)).trakt, true, 'the profile that was left keeps its sign-ins');
  assert.equal((await third.reply('profile.set', { id: 'gone' })).body.code, 'profile');
  assert.equal(body.profiles.length, 2);
});

test('removing a profile deletes what it had, and unlinks its devices without giving them to someone else', async () => {
  third.send('key.set', { torboxKey: 'third-pass' });
  third.send('positions', { records: [record('torrent:3:4')] });
  await until('it to be saved', () => readFileSync(tv.database, 'utf8').includes('torrent:3:4'));
  const { id } = row('config').profiles[2];
  await tv.call('chooseProfile', { id });
  await tv.call('removeProfile', { id });
  await until('the rows to go', () => !rows().some(({ name }) => name.startsWith(`p:${id}:`)));
  assert.ok(!/third-pass|torrent:3:4/.test(readFileSync(tv.database, 'utf8')));
  const welcome = await connect(third);
  assert.equal(welcome.profile, undefined, 'the device chooses again');
  assert.equal(welcome.profiles.length, 2);
  // The first profile can go too. Everything from before there were profiles belongs to it.
  await tv.call('removeProfile', { id: '1' });
  await until('the rows to go', () => !rows().some(({ name }) => name !== 'config' && !name.startsWith('p:')));
  assert.equal(row('config').torboxKey, '');
  await until('Trakt to be signed out', () => trakt.asked.includes('POST /oauth/revoke'));
  const { body } = await (async () => { await third.reply('hello', { deviceId: 'x' }).catch(() => {}); await connect(luke); return luke.hello(); })();
  assert.equal(body.profile, undefined, 'also with one profile left, a device does not join it by itself');
  await tv.call('removeProfile', { id: row('config').profiles[0].id });
  assert.equal(row('config').profiles.length, 1, 'the last profile stays');
  const two = await connect(second);
  assert.deepEqual(files(await second.next('positions')), ['torrent:1:2', 'torrent:2:2']);
  assert.equal(two.library, 'three');
});

test('everything is still apart after a restart', async () => {
  await tv.closeApp();
  await tv.stopService();
  await tv.startService();
  await tv.openApp();
  await until('the second library', async () => (await tv.text()).includes('Second movie'));
  assert.ok(!(await tv.text()).includes('Who is watching?'), 'one profile is left');
  assert.ok(!/First movie|Only first/.test(readFileSync(tv.database, 'utf8')));
  assert.equal((await connect(second)).hasKey, true);
});

test('nothing went wrong in the app, and the log holds no private details', async () => {
  assert.deepEqual(tv.errors, []);
  const log = JSON.stringify((await tv.call('log')).events);
  assert.ok(!/pass|sample-client|access-|refresh-|http|movie|title|Second|Profile 1/i.test(log), log);
});
