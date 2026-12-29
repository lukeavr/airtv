import assert from 'node:assert/strict';
import http from 'node:http';
import { test } from 'node:test';
import { build } from 'esbuild';

/** The shared Stremio rules, bundled on their own so that they need no browser or service. */
async function rules() {
  const { outputFiles } = await build({ entryPoints: ['service/src/stremio.ts'], bundle: true, platform: 'node', format: 'esm', write: false });
  return import(`data:text/javascript,${encodeURIComponent(outputFiles[0].text)}`);
}

test('Stremio rules: addon addresses, stream replies and torrent choices', async () => {
  const { normalizeAddon, torrentHash, base32Hash, parseStreams, pickVideo, quality, resolveLink, streamPath, streamLanguages, hasSubtitles } = await rules();
  const { languageLine } = await import(`data:text/javascript,${encodeURIComponent((await build({ entryPoints: ['../shared/streams.ts'], bundle: true, format: 'esm', write: false })).outputFiles[0].text)}`);
  assert.equal(normalizeAddon(' https://torrentio.strem.fun/manifest.json/ '), 'https://torrentio.strem.fun');
  assert.equal(normalizeAddon('https://example.com/addon/'), 'https://example.com/addon');
  assert.equal(normalizeAddon('https://example.com/addon/manifest.json'), 'https://example.com/addon');
  assert.equal(normalizeAddon('ftp://example.com'), undefined);
  assert.equal(normalizeAddon('example.com'), undefined);
  assert.equal(torrentHash(undefined, 'magnet:?xt=urn:btih:ABC'), undefined);
  assert.equal(torrentHash(undefined, 'magnet:?xt=urn:btih:61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9'), '61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9');
  assert.equal(torrentHash('03dd34fea0ff15a451c1723062a901aa3a0ad458', undefined), '03dd34fea0ff15a451c1723062a901aa3a0ad458');
  assert.equal(base32Hash('MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U'), '6162636465666768696a6b6c6d6e6f7071727374');
  assert.equal(streamPath('tmdb:603', 'movie'), 'stream/movie/tmdb:603.json');
  assert.equal(streamPath('tt0133093', 'show', 1, 2), 'stream/series/tt0133093:1:2.json');
  // Torrentio with a TorBox key answers links, with the hash and file index in the address.
  assert.deepEqual(resolveLink('https://torrentio.strem.fun/resolve/torbox/key/61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9/Film.mkv/2'), { hash: '61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9', fileIndex: 2 });
  assert.equal(resolveLink('https://example.com/resolve/torbox/key/MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U/Film.mkv/1')?.hash, '6162636465666768696a6b6c6d6e6f7071727374', 'a base32 hash in a link');
  assert.equal(resolveLink('https://example.com/resolve/torbox/key/short/Film.mkv/1'), undefined, 'a link that is not a hash is left out');
  assert.equal(resolveLink('https://example.com/resolve/realdebrid/key/61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9/Film.mkv/1'), undefined, 'TorBox does not get what is for another service');
  assert.equal(resolveLink('https://example.com/video.mp4'), undefined);
  const offers = parseStreams({ streams: [
    { title: 'Direct link', url: 'https://example.com/video.mp4' },
    { name: 'Addon\n1080p', title: 'Film 1080p\n👤 7 💾 1.5 GB', infoHash: '61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9' },
    { name: 'Magnet only', title: 'Film', magnet: 'magnet:?xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458' },
    { name: '', title: '' },
  ] }, 'An addon');
  assert.equal(offers.length, 3);
  assert.deepEqual(offers.shift(), { addon: 'An addon', title: 'Direct link', quality: '', link: 'https://example.com/video.mp4' });
  assert.equal(offers[0].hash, '61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9');
  assert.equal(offers[0].seeders, 7);
  assert.equal(offers[0].size, 1500000000);
  assert.equal(offers[0].quality, '1080p');
  assert.ok(offers[0].magnet.includes('xt=urn:btih:61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9'));
  assert.ok(offers[0].magnet.includes('tr=udp'));
  assert.equal(offers[1].magnet, 'magnet:?xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458');
  const links = parseStreams({ streams: [
    { name: '[TB+] Torrentio\n4k HDR', title: 'Film 2160p\n\n👤 3 💾 9 GB', url: 'https://torrentio.strem.fun/resolve/torbox/key/03dd34fea0ff15a451c1723062a901aa3a0ad458/Film.2160p.mkv/1/Film.2160p.mkv' },
    { name: 'Torrentio\nTB error', title: 'Invalid TorBox ApiKey/Token!', url: 'https://torrentio.strem.fun/videos/failed_access_v3.mp4' },
  ] }, 'Torrentio');
  assert.equal(links.length, 1, 'only the resolve link is a torrent');
  assert.equal(links[0].hash, '03dd34fea0ff15a451c1723062a901aa3a0ad458');
  assert.equal(links[0].fileIndex, 1);
  assert.ok(links[0].magnet.includes('xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458'));
  assert.equal(quality('The.Matrix.1999.2160p.HDR.TrueHD.Atmos'), '4K, HDR, Atmos');
  assert.equal(quality('2160p DV Remux'), '4K, Dolby Vision, Remux');
  assert.throws(() => parseStreams({}, ''), (error) => error.code === 'badReply');
  const files = [
    { id: 0, name: 'Read me.txt', size: 10 },
    { id: 1, name: 'sample.mkv', size: 100_000_000 },
    { id: 2, name: 'Film.720p.mkv', size: 2e9 },
    { id: 3, name: 'Film.1080p.mkv', size: 4e9 },
  ];
  assert.equal(pickVideo(files)?.id, 3, 'the largest real video');
  assert.equal(pickVideo(files, 2)?.id, 2, 'the chosen index');
  assert.equal(pickVideo(files, undefined, 'Film.720p.mkv')?.id, 2, 'the addon file name');
  assert.equal(pickVideo(files.filter(({ id }) => id !== 3)).id, 2, 'the sample is left out');
  // Languages come from the last line of Torrentio's title, and are shown up to three, then counted.
  assert.deepEqual(streamLanguages('Film\n👤 5 💾 1 GB ⚙️ x\n🇬🇧 / 🇷🇺'), ['🇬🇧', '🇷🇺']);
  assert.deepEqual(streamLanguages('Film\n👤 5 💾 1 GB ⚙️ x\nMulti Audio / 🇬🇧 / 🇮🇹 / 🇵🇹 / 🇰🇷 / 🇨🇳'), ['Multi Audio', '🇬🇧', '🇮🇹', '🇵🇹', '🇰🇷', '🇨🇳']);
  assert.deepEqual(streamLanguages('Film 2160p\n👤 5 💾 1 GB ⚙️ x'), [], 'the stats line is not languages');
  assert.deepEqual(streamLanguages('just a filename.mkv'), [], 'a file name is not a language');
  assert.equal(languageLine(['🇬🇧']), '🇬🇧');
  assert.equal(languageLine(['🇬🇧', '🇷🇺', '🇮🇹', '🇫🇷']), '🇬🇧 🇷🇺 🇮🇹 +1');
  assert.equal(languageLine(undefined), '');
  // A subtitle mark only when Torrentio with TorBox names the file's OpenSubtitles hash.
  assert.equal(hasSubtitles({ videoHash: 'abc123' }), true);
  assert.equal(hasSubtitles({ filename: 'Film.mkv' }), false);
  assert.equal(hasSubtitles({ videoHash: '  ' }), false);
  const marked = parseStreams({ streams: [
    { name: 'Torrentio\n4k HDR', title: 'Film 2160p\n👤 5 💾 9 GB\n🇬🇧 / 🇷🇺 / 🇮🇹 / 🇫🇷', infoHash: '61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9', behaviorHints: { videoHash: 'abc' } },
    { name: 'Torrentio\n1080p', title: 'Film 1080p\n👤 3 💾 2 GB', infoHash: '03dd34fea0ff15a451c1723062a901aa3a0ad458' },
  ] }, 'Torrentio');
  assert.deepEqual(marked[0].languages, ['🇬🇧', '🇷🇺', '🇮🇹', '🇫🇷']);
  assert.equal(marked[0].subtitles, true);
  assert.equal(marked[1].languages, undefined);
  assert.equal(marked[1].subtitles, undefined);
});

const HASH = '61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9';

test('MediaFusion, AIOStreams and Comet show the same things as Torrentio', async () => {
  const { parseStreams, streamLanguages, hasSubtitles, normalizeAddon } = await rules();
  // MediaFusion with a TorBox key: the hash is in its link, so AirTV can add the torrent by itself.
  const [fusion, hidden, real] = parseStreams({ streams: [
    {
      name: 'MediaFusion 🧲 TRB ⚡️ 1080p',
      description: '🎨 HDR10 📺 WEB-DL 🎞️ hevc\n📦 4.2 GB 👤 31\n🌐 English + Hindi\n🔗 Sample source',
      url: `https://fusion.example/streaming_provider/D-sample/playback/torbox/${HASH}/1/2`,
      behaviorHints: { filename: 'Sample.Show.S01E02.1080p.mkv' },
    },
    { name: 'MediaFusion 🧲 TRB ⏳ 720p', description: '📦 1 GB', url: 'https://fusion.example/streaming_provider/D-sample/playback/torbox/T-sample' },
    { name: 'MediaFusion 🧲 RD ⚡️ 1080p', description: '📦 1 GB', url: `https://fusion.example/streaming_provider/D-sample/playback/realdebrid/${HASH}` },
  ] }, 'MediaFusion');
  assert.equal(fusion.hash, HASH);
  assert.equal(fusion.link, undefined);
  assert.deepEqual([fusion.title, fusion.quality, fusion.seeders, fusion.size, fusion.service], ['Sample.Show.S01E02.1080p.mkv', '1080p, HDR', 31, 4200000000, 'torbox']);
  assert.deepEqual(fusion.languages, ['🇬🇧', '🇮🇳']);
  assert.equal(hidden.hash, undefined);
  assert.equal(hidden.link, 'https://fusion.example/streaming_provider/D-sample/playback/torbox/T-sample');
  assert.deepEqual([hidden.service, hidden.waits], ['torbox', true]);
  assert.deepEqual([real.hash, real.service, real.waits], [undefined, 'realdebrid', undefined]);
  // AIOStreams, in its standard look and in the one after Google Drive.
  const link = 'https://aio.example/api/v1/debrid/playback/sample/-/sample/sample/Film.mkv';
  const [first, second] = parseStreams({ streams: [
    { name: '[TB+] AIOStreams 2160p\nHDR', description: 'Film.2160p.mkv\n💾9 GB 👤4 ⚙️Sample\n🇬🇧 / 🇫🇷 Subs / 🇬🇧 / 🇪🇸', url: link, behaviorHints: { filename: 'Film.2160p.mkv', videoSize: 9000000000 } },
    { name: '[RD⏳] AIOStreams 1080p', description: '🎥 WEB-DL\n📦 3 GB 👥 8\n🌎 English | Dual Audio | Unknown 📝 English | Dutch\n📁 Film.1080p.mkv', url: link, behaviorHints: { filename: 'Film.1080p.mkv' } },
  ] }, 'AIOStreams');
  assert.deepEqual(first, { addon: 'AIOStreams', title: 'Film.2160p.mkv', quality: '4K, HDR', link, service: 'torbox', seeders: 4, languages: ['🇬🇧', '🇫🇷'], subtitles: true, size: 9000000000, fileName: 'Film.2160p.mkv' });
  assert.deepEqual([second.service, second.waits, second.seeders, second.languages, second.subtitles], ['realdebrid', true, 8, ['🇬🇧', 'Dual Audio'], true]);
  // Comet.
  const [comet] = parseStreams({ streams: [
    { name: '[RD⚡] Comet 1080p', description: '📄 Film.1080p.mkv\n📹 hevc\n👤 12 💾 2.5 GB 🔎 Sample\n🇬🇧/🌎', url: `https://comet.example/x/playback/${HASH}/0/1/n/n` },
  ] }, 'Comet');
  assert.deepEqual([comet.title, comet.service, comet.seeders, comet.size, comet.languages], ['Film.1080p.mkv', 'realdebrid', 12, 2500000000, ['🇬🇧', 'Multi Audio']]);
  assert.deepEqual(streamLanguages('Quality: WEB-DL\nName: Film.mkv\nSize: 2 GB | Source: x\nLanguages: English, Italian | Subtitles: English'), ['🇬🇧', '🇮🇹']);
  assert.equal(hasSubtitles({}, 'Film\nMulti Subs / 🇬🇧'), false, 'Multi Subs is one of Torrentio’s languages');
  // A size is not TorBox's short name.
  assert.equal(parseStreams({ streams: [{ name: 'Addon 1.2 TB', title: 'Film', url: link }] }, 'Addon')[0].service, undefined);
  assert.equal(normalizeAddon('stremio://aio.example/stremio/sample%2Fsettings/manifest.json'), 'https://aio.example/stremio/sample%2Fsettings');
});

test('what an addon says is wrong is shown, and is not a stream', async () => {
  const { parseStreams, streamNotes } = await rules();
  const body = { streams: [
    { name: '[❌] AIOStreams', description: 'The key for TorBox is not right.', externalUrl: 'https://github.com/' },
    { name: 'Torrentio\nRD error', title: 'Invalid RealDebrid ApiKey/Token!', url: 'https://torrentio.strem.fun/videos/failed_access_v3.mp4' },
    { name: '📊 Statistics', description: '12 streams in 3 s', externalUrl: 'stremio:///' },
    { name: 'Newsgroups', description: 'Film', nzbUrl: 'https://example.com/film.nzb' },
    { name: 'Needs headers', description: 'Film', url: 'https://example.com/film.mkv', behaviorHints: { proxyHeaders: { request: { Referer: 'x' } } } },
  ] };
  assert.deepEqual(parseStreams(body, 'x'), []);
  assert.deepEqual(streamNotes(body), ['The key for TorBox is not right.', 'Invalid RealDebrid ApiKey/Token!', '2 streams are of a kind that AirTV cannot play.']);
});

test('the best stream comes first, and an ID of a link says which title it is', async () => {
  const { outputFiles } = await build({ entryPoints: ['../shared/streams.ts'], bundle: true, format: 'esm', write: false });
  const { bestFirst, linkFile, linkedItem } = await import(`data:text/javascript,${encodeURIComponent(outputFiles[0].text)}`);
  const offer = (title, quality, more) => ({ addon: '', title, quality, ...more });
  const sorted = [
    offer('none', ''), offer('late', '4K, HDR', { waits: true }), offer('full', '1080p', { seeders: 900 }), offer('small', '4K', { size: 1 }), offer('large', '4K, HDR', { size: 9 }), offer('seeded', '4K', { seeders: 1 }),
  ].sort(bestFirst).map(({ title }) => title);
  assert.deepEqual(sorted, ['seeded', 'large', 'small', 'full', 'none', 'late']);
  assert.equal(linkFile({ kind: 'movie', number: 603 }), 'link:1206:0');
  assert.deepEqual(linkedItem('link:1206:0'), { kind: 'movie', number: 603 });
  assert.equal(linkFile({ kind: 'show', number: 7, season: 2, episode: 13 }), 'link:15:200013');
  assert.deepEqual(linkedItem('link:15:200013'), { kind: 'show', number: 7, season: 2, episode: 13 });
  assert.equal(linkedItem('torrent:1:2'), undefined);
});

test('an addon’s link is followed to the video, and never to a video that only says something', async () => {
  const { followLink } = await rules();
  const pages = {
    '/film': [302, { Location: '/again' }],
    '/again': [307, { Location: 'http://localhost:9207/cdn/film.mkv' }],
    '/cdn/film.mkv': [206, { 'Content-Range': 'bytes 0-0/5000000000' }],
    '/wait': [302, { Location: '/static/downloading.mp4' }],
    '/static/downloading.mp4': [206, { 'Content-Range': 'bytes 0-0/7882748' }],
    '/unknown': [302, { Location: '/other/notice.mp4' }],
    '/other/notice.mp4': [200, { 'Content-Length': '150000' }],
    '/loop': [302, { Location: '/loop' }],
    '/file': [302, { Location: 'file:///etc/passwd' }],
    '/page': [200, { 'Content-Type': 'text/html' }],
  };
  const server = http.createServer((request, response) => {
    const [status, headers] = pages[request.url] ?? [404, {}];
    response.writeHead(status, headers);
    response.end();
  }).listen(9207);
  const ask = (path) => followLink(`http://localhost:9207${path}`).catch((error) => error.reason);
  try {
    assert.equal(await ask('/film'), 'http://localhost:9207/cdn/film.mkv');
    assert.equal(await ask('/wait'), 'waiting');
    for (const path of ['/unknown', '/loop', '/file', '/page', '/missing']) assert.equal(await ask(path), 'ended', path);
    assert.equal(await followLink('').catch((error) => error.reason), 'ended');
  } finally {
    server.closeAllConnections();
    server.close();
  }
});
