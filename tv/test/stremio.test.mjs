import assert from 'node:assert/strict';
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
  assert.equal(resolveLink('https://example.com/resolve/realdebrid/key/MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U/Film.mkv/1')?.hash, '6162636465666768696a6b6c6d6e6f7071727374', 'a base32 hash in a link');
  assert.equal(resolveLink('https://example.com/resolve/realdebrid/key/short/Film.mkv/1'), undefined, 'a link that is not a hash is left out');
  assert.equal(resolveLink('https://example.com/video.mp4'), undefined);
  const offers = parseStreams({ streams: [
    { title: 'Direct link', url: 'https://example.com/video.mp4' },
    { name: 'Addon\n1080p', title: 'Film 1080p\n👤 7 💾 1.5 GB', infoHash: '61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9' },
    { name: 'Magnet only', title: 'Film', magnet: 'magnet:?xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458' },
    { name: '', title: '' },
  ] }, 'An addon');
  assert.equal(offers.length, 2);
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
