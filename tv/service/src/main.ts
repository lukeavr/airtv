import { randomBytes } from 'crypto';
import Service, { type Message } from 'webos-service';
import type { AppEvent } from '../../../shared/internal';
import { type Handoff, NO_TRACKS, type StreamOffer, type StreamSource } from '../../../shared/protocol';
import { readWebSubtitle } from '../../../shared/subtitles';
import { version } from '../../app/static/appinfo.json';
import { createCertificate } from './certificate';
import { Discovery } from './discovery';
import { Hub } from './hub';
import { type Home, openHome } from './home';
import { itemOf } from './library';
import { localId } from './local';
import { errorName, log, recentEvents } from './log';
import { chapters } from './mkv';
import { MovieDatabase } from './moviedb';
import { Skips } from './skips';
import { type Config, DatabaseStore, type Settings } from './store';
import { Subtitles } from './subtitles';
import { addStream, askAddon, followLink, isGone, manifestName, normalizeAddon, StremioError } from './stremio';
import { TorBox, TorBoxError } from './torbox';
import { Trakt } from './trakt';
import { Twitch, TwitchError } from './twitch';
import { linkedItem, linkFile } from '../../../shared/streams';
import { TwitchAccount, TwitchSignInError } from './twitchaccount';
import { twitchChannel } from '../../../shared/twitch';

const service = new Service('app.airtv.tv.service');
const torbox = new TorBox(process.env.AIRTV_TORBOX);
const skips = new Skips(process.env.AIRTV_SKIPS, process.env.AIRTV_SKIPDB, process.env.AIRTV_INTRODB);
const subtitles = new Subtitles(process.env.AIRTV_SUBTITLES, process.env.AIRTV_SUBTITLES);
const twitch = new Twitch(process.env.AIRTV_TWITCH);
const movies = new MovieDatabase(process.env.AIRTV_TMDB);

const callDatabase = (method: string, params: object): Promise<any> =>
  new Promise((resolve, reject) => {
    service.call(`luna://com.palm.db/${method}`, params, ({ payload }) => {
      if (payload.returnValue) resolve(payload);
      else reject(Object.assign(new Error('database'), { code: payload.errorCode ?? 'DATABASE' }));
    });
  });

interface Running {
  hub: Hub;
}

/** What a method works with: the profile that was on the screen when it was asked. It stays that one, also when the TV changes to another. */
interface Parts extends Running, Pick<Home, 'positions' | 'library' | 'local' | 'settings'> {
  home: Home;
}

let running: Promise<Running> | undefined;

async function start(): Promise<Running> {
  const store = new DatabaseStore(callDatabase);
  const saved = await store.load();
  let config: Config | undefined = saved.get('config');
  if (!config) {
    config = {
      tvId: randomBytes(16).toString('hex'),
      tvName: 'Living room TV',
      devices: [],
      torboxKey: '',
      stremio: [],
      ...(await createCertificate()),
    };
    await store.save('config', config);
  }
  const settings = config;
  const saveConfig = () => void store.save('config', settings);
  const stand = process.env.AIRTV_TRAKT;
  let discovery: Discovery | undefined;
  const hub: Hub = new Hub(
    settings,
    (profile) => {
      const home = openHome(profile, store, saved, settings, saveConfig);
      home.trakt = new Trakt(home.store, home.store.saved, () => hub.look(home), () => hub.traktChanged(home), stand, stand);
      home.twitch = new TwitchAccount(home.store, () => hub.twitchChanged(home), process.env.AIRTV_TWITCH);
      return home;
    },
    store.kind,
    version,
    saveConfig,
    (name) => discovery?.rename(name),
  );
  hub.twitch = twitch;
  await hub.listen();
  discovery = new Discovery(settings.tvId, settings.tvName, hub.port);
  discovery.start();
  // Without this, the TV stops the service soon after the app closes.
  service.activityManager.create('airtv', () => {});
  return { hub };
}

/** Starts the service once. A failed start can be tried again. */
function ready(): Promise<Running> {
  if (!running) {
    running = start().catch((error) => {
      log(`Start failed: ${errorName(error)}`);
      running = undefined;
      throw error;
    });
  }
  return running;
}

/**
 * Registers a method that answers with a promise. The app says which profile it shows. When another one has just taken over,
 * what was asked for the old one is refused.
 */
function method(name: string, work: (parts: Parts, payload: any) => Promise<object | void> | object | void): void {
  service.register(name, async (message) => {
    try {
      const { hub } = await ready();
      const payload = message.payload ?? {};
      const { home } = hub;
      if (payload.profile !== undefined && payload.profile !== home.profile.id) throw Object.assign(new Error('profile'), { code: 'PROFILE' });
      const { positions, library, local, settings } = home;
      const reply = await work({ hub, home, positions, library, local, settings }, payload);
      message.respond({ returnValue: true, ...reply });
    } catch (error) {
      log(`${name} failed: ${errorName(error)}`);
      const reason = error instanceof TorBoxError || error instanceof TwitchError ? error.reason : undefined;
      const code = error instanceof StremioError || error instanceof TwitchSignInError ? error.code : errorName(error);
      message.respond({ returnValue: false, errorCode: code, reason });
    }
  });
}

const apps = new Map<string, (event: AppEvent) => void>();
service.register(
  'events',
  async (message: Message) => {
    try {
      const { hub } = await ready();
      const send = (event: AppEvent) => message.respond({ returnValue: true, ...event });
      apps.set(message.uniqueToken, send);
      hub.attachApp(send);
    } catch (error) {
      message.respond({ returnValue: false, errorCode: errorName(error) });
    }
  },
  async (message: Message) => {
    const send = apps.get(message.uniqueToken);
    apps.delete(message.uniqueToken);
    if (send) (await ready()).hub.detachApp(send);
  },
);

method('report', ({ hub }, payload) => hub.report(payload.report));

method('cancelPairing', ({ hub }) => hub.cancelPairing());

// Profiles. The app gets a new snapshot after each change.

method('chooseProfile', ({ hub }, { id }) => hub.chooseProfile(String(id)));

method('addProfile', ({ hub }, { name }) => ({ id: hub.addProfile(name) }));

method('renameProfile', ({ hub }, { id, name }) => hub.renameProfile(String(id), name));

method('removeProfile', ({ hub }, { id }) => hub.removeProfile(String(id)));

/** Unlinks an iPhone or iPad from the profile on the screen. */
method('unlinkDevice', ({ hub }, { id }) => hub.unlink(String(id)));

// Twitch: what its button opens, and the sign-in for the channels that are followed

method('chooseTwitch', ({ home }, payload) => home.twitch.choose(payload));

method('twitchSignIn', ({ home }) => home.twitch.start(home.online?.twitchClient ?? ''));

method('twitchCheck', ({ home }) => home.twitch.check());

method('twitchSignOut', ({ home }) => home.twitch.signOut());

method('twitchLive', ({ home }) => home.twitch.live());

/** A link to a video: from TorBox, or by following the addon's own link that was kept with the title. */
function linkTo(file: string, settings: Settings): Promise<string> {
  return linkedItem(file) ? followLink(settings.sources?.[file]?.link ?? '') : torbox.link(file, settings.torboxKey);
}

/** Starts a video that the TV already knows, with a link it asks for itself. */
method('open', async ({ hub, home, settings, positions }, { file, title, folder, position, srt, next, source, audio, subtitle }) => {
  const channel = twitchChannel(file);
  const stream = channel ? await twitch.stream(channel) : { link: await linkTo(file, settings) };
  const known = positions.get(file);
  const handoff: Handoff = {
    file,
    ...stream,
    title: known?.title ?? title ?? '',
    folder: known?.folder ?? folder ?? '',
    position: position ?? home.start(file, source),
    duration: known?.duration ?? 0,
    audio: Number.isInteger(audio) ? Number(audio) : known?.extras?.audio ?? 0,
    subtitle: typeof subtitle === 'string' ? subtitle : known?.extras?.subtitle ?? 'off',
    srt: known?.extras?.srt ?? srt ?? [],
    next: next ?? known?.extras?.next ?? [],
    tracks: known?.extras?.tracks ?? NO_TRACKS,
    deviceName: known?.device ?? '',
    source: source ?? settings.sources?.[file],
  };
  hub.playing(home, handoff);
  return { handoff };
});

/** The library, a few titles at a time, because it can be too large for one reply. */
method('library', ({ library }, { from }) => library.page(Number(from) || 0));

/** The titles added by hand, a few at a time, and which library this TV shows. */
method('local', ({ local }, { from }) => local.page(Number(from) || 0));

/** Adds a title to the local library, or removes it. Nothing changes in TorBox. */
method('keep', async ({ hub, home, library }, { title, isIn }) => {
  const id = localId(title?.id);
  if (!id) return;
  if (!isIn) return hub.keep(home, { ...title, id }, false);
  // Trakt only gives the name of a show. Anything else has its picture, and does not have to wait.
  const known = title.poster && title.genres ? title : { ...title, ...(await movies.title(id, library.movieKey)) };
  hub.keep(home, { ...known, id }, true);
  // A list in Explore does not say what a title is about, which is one of the filters.
  if (!known.themes) void movies.title(id, library.movieKey).then((details) => details && hub.learn(home, id, details));
});

method('showLibrary', ({ hub, home }, { source }) => hub.showLibrary(home, source === 'torbox' ? 'torbox' : 'local'));

/** Marks files as watched or not, in this order, so that the last one is the newest. */
method('mark', ({ hub, home }, { files, watched }) => hub.mark(home, files, !!watched));

/** Removes the next episode of a show from Continue Watching. */
method('hideNext', ({ hub, home }, { show }) => hub.hideNext(home, Number(show)));

method('watched', ({ positions }) => ({ watched: positions.all() }));

/** Every episode of a show, for marking it as watched. Nothing when the list could not be read in full. */
method('episodes', async ({ library }, { id }) => ({ seasons: await movies.episodes(id, library.movieKey) }));

/** What The Movie Database knows about a title, and about one of its seasons. */
method('about', async ({ library }, { id, season }) => ({ about: await movies.about(id, season, library.movieKey) }));

/** The parts of a video that can be skipped. A video that came from an addon has its title in the saved sources. */
method('skips', async ({ library, settings }, { file, link, duration }) => {
  const id = String(file);
  const item = library.item(id) ?? itemOf(settings.sources?.[id]);
  return {
    parts: await skips.parts({
      file: id,
      item,
      duration: Number(duration),
      imdb: async () => item && movies.imdb(`${item.kind}:${item.number}`, library.movieKey),
      chapters: async () => (link ? chapters(String(link)) : []),
    }),
  };
});

/** The episode after the one playing, when The Movie Database knows it. */
method('next', async ({ library, settings }, { file }) => {
  const item = library.item(String(file)) ?? itemOf(settings.sources?.[String(file)]);
  return await movies.next(item, library.movieKey);
});

/** Asks the paired iPad or iPhone to refresh, forgets the Explore lists so they are fetched again, and sends a fresh snapshot. */
method('refresh', ({ hub }) => {
  // The lists change every day, and a refresh asks The Movie Database again. Title details are kept.
  movies.clearLists();
  return { devices: hub.askRefresh() };
});

// Stremio addons

/** The addons kept on the TV. */
method('addons', ({ settings }) => ({ addons: settings.stremio ?? [], filter: settings.streamFilter ?? {} }));

/** Keeps what the list of streams shows, for every title from now on. */
method('filterStreams', ({ settings, home }, { service, addon }) => {
  settings.streamFilter = {
    ...(service === 'torbox' || service === 'realdebrid' ? { service } : {}),
    ...(typeof addon === 'string' && addon ? { addon } : {}),
  };
  home.saveSettings();
});

/** Checks a new addon's address and name, and keeps it. Returns the addon's name. */
method('addAddon', async ({ settings, hub, home }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  if (!normalized) throw new StremioError('badUrl');
  const existing = (settings.stremio ?? []).find((addon) => addon.address === normalized);
  if (existing?.name) return { address: normalized, name: existing.name };
  const name = await manifestName(normalized);
  hub.setAddon(home, normalized, name);
  return { address: normalized, name };
});

/** Forgets an addon. */
method('removeAddon', ({ hub, home }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  if (normalized) hub.setAddon(home, normalized);
});

/** Asks an addon for its manifest again, to show its name or why it did not answer. */
method('testAddon', async ({ settings, hub, home }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  if (!normalized) throw new StremioError('badUrl');
  const name = await manifestName(normalized);
  if ((settings.stremio ?? []).some((addon) => addon.address === normalized)) hub.setAddon(home, normalized, name);
  return { name };
});

/** The streams one addon offers for a title, with what went wrong. The app asks every addon at once, and shows each answer as it comes. */
method('streams', async ({ settings, library }, { id, season, episode, addon: address }) => {
  const addon = (settings.stremio ?? []).find((other) => other.address === address);
  const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(id ?? '')) ?? [];
  if (!addon || !number) return { streams: [], problems: [] };
  const imdb = await movies.imdb(String(id), library.movieKey);
  return askAddon(
    addon,
    number,
    kind === 'show' ? 'show' : 'movie',
    Number.isInteger(season) ? Number(season) : undefined,
    Number.isInteger(episode) ? Number(episode) : undefined,
    imdb,
  );
});

/** What The Movie Database says about a title, for a card of a title that is not in the library. */
method('details', async ({ library }, { id }) => ({ details: await movies.title(String(id ?? ''), library.movieKey) }));

/** Starts a chosen stream: a torrent is added to TorBox first, and an addon's own link is followed to its video. */
method('playStream', async ({ settings, hub, home, positions }, { stream, title, id, name, season, episode, audio, subtitle }: {
  stream: StreamOffer;
  id?: string;
  title?: string;
  name?: string;
  season?: number;
  episode?: number;
  audio?: number;
  subtitle?: string;
}) => {
  const { hash, magnet } = stream ?? {};
  const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(id ?? '')) ?? [];
  let video: { file: string; link: string; name: string; folder: string };
  if (typeof stream?.link === 'string' && number) {
    const file = linkFile({ kind: kind as 'movie' | 'show', number: Number(number), season: Number(season) || 0, episode: Number(episode) || 0 });
    video = { file, link: await followLink(stream.link), name: stream.fileName || stream.title, folder: name || title || stream.title };
  } else {
    if (typeof magnet !== 'string' || typeof hash !== 'string' || !/^[a-f0-9]{40}$/i.test(hash)) {
      throw Object.assign(new Error('bad stream'), { code: 'BAD_STREAM' });
    }
    if (!settings.torboxKey) throw new TorBoxError('noKey', 'NO_KEY');
    const playable = await addStream(torbox, { ...stream, hash, magnet }, settings.torboxKey);
    const file = `torrent:${playable.torrent.id}:${playable.file.id}`;
    video = { file, link: await torbox.link(file, settings.torboxKey), name: playable.file.name.split('/').pop() || stream.title, folder: playable.torrent.name };
  }
  const { file, link } = video;
  // A video that was played before carries on from where it was left.
  const known = positions.get(file);
  const source: StreamSource | undefined = /^(movie|show):\d+(?:@\d+)?$/.test(String(id ?? ''))
    ? { id: String(id), name: name || title || video.folder, kind: String(id).startsWith('show:') ? 'show' : 'movie',
      season: Number.isInteger(season) ? Number(season) : undefined, episode: Number.isInteger(episode) ? Number(episode) : undefined, provider: stream.addon || undefined,
      ...(stream.link ? { link: stream.link, fileName: stream.fileName } : {}) }
    : undefined;
  const handoff: Handoff = {
    file,
    link,
    title: title || video.name,
    folder: video.folder,
    position: home.start(file, source),
    duration: known?.duration ?? 0,
    audio: Number.isInteger(audio) ? Number(audio) : known?.extras?.audio ?? 0,
    subtitle: typeof subtitle === 'string' ? subtitle : known?.extras?.subtitle ?? 'off',
    srt: known?.extras?.srt ?? [],
    next: [],
    tracks: known?.extras?.tracks ?? NO_TRACKS,
    deviceName: known?.device ?? '',
    source,
  };
  hub.playing(home, handoff);
  return { handoff };
});

/** Titles to look around in, whether or not they are in TorBox. */
method('explore', ({ library }, { query, page }) => movies.explore(query, Number(page) || 1, library.movieKey));

/** Gives a new link if the old one is refused. */
method('renew', async ({ settings }, { file, link }) => {
  const channel = twitchChannel(file);
  if (channel) return { refused: true, ...(await twitch.stream(channel)) };
  if (!(await (linkedItem(file) ? isGone(link) : torbox.isRefused(link)))) return { refused: false };
  return { refused: true, link: await linkTo(file, settings) };
});

/** The text of a separate subtitle file, or of one found online. */
method('subtitles', async ({ settings }, { file }) => {
  const web = readWebSubtitle(String(file));
  return { text: web ? await subtitles.text(web.file) : await torbox.subtitles(file, settings.torboxKey) };
});

/** English subtitles for the movie or episode in a video, best first. */
method('findSubtitles', async ({ library, settings }, { file, link, folder, duration }) => {
  const id = String(file);
  const item = library.item(id) ?? itemOf(settings.sources?.[id]);
  const imdb = item && (await movies.imdb(`${item.kind}:${item.number}`, library.movieKey));
  const name = library.title(id)?.files.find((other) => other.file === id)?.name ?? settings.sources?.[id]?.fileName ?? String(folder ?? '');
  return { found: await subtitles.find(item, imdb, { file: id, link: String(link ?? ''), name, duration: Number(duration) || 0 }) };
});

method('log', () => ({ events: recentEvents() }));
