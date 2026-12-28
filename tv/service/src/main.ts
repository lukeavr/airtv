import { randomBytes } from 'crypto';
import Service, { type Message } from 'webos-service';
import type { AppEvent } from '../../../shared/internal';
import { type Handoff, NO_TRACKS, type StreamOffer, type StreamSource } from '../../../shared/protocol';
import { readWebSubtitle } from '../../../shared/subtitles';
import { version } from '../../app/static/appinfo.json';
import { createCertificate } from './certificate';
import { Discovery } from './discovery';
import { Hub } from './hub';
import { itemOf, Library } from './library';
import { LocalLibrary, localId } from './local';
import { errorName, log, recentEvents } from './log';
import { chapters } from './mkv';
import { MovieDatabase } from './moviedb';
import { Positions } from './positions';
import { Skips } from './skips';
import { type Config, DatabaseStore } from './store';
import { Subtitles } from './subtitles';
import { addStream, allStreams, manifestName, normalizeAddon, StremioError } from './stremio';
import { TorBox, TorBoxError } from './torbox';
import { Trakt } from './trakt';
import { Twitch, TwitchError } from './twitch';
import { UpNext } from './upnext';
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
  config: Config;
  positions: Positions;
  library: Library;
  local: LocalLibrary;
  /** Saves the config after something outside the hub changed it. */
  saveConfig: () => void;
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
  // A configuration from before addons existed has none yet.
  settings.stremio ??= [];
  const positions = new Positions(store, saved);
  const library = new Library(store, saved);
  const local = new LocalLibrary(store, saved);
  let discovery: Discovery | undefined;
  const hub = new Hub(
    settings,
    positions,
    library,
    new UpNext(store, saved),
    local,
    store.kind,
    version,
    () => void store.save('config', settings),
    (name) => discovery?.rename(name),
  );
  const stand = process.env.AIRTV_TRAKT;
  hub.trakt = new Trakt(store, saved, () => hub.look(), () => hub.traktChanged(), stand, stand);
  hub.twitch = twitch;
  hub.appearance = saved.get('appearance');
  hub.saveAppearance = (appearance) => void store.save('appearance', appearance);
  hub.online = saved.get('online');
  hub.saveOnline = (online) => void store.save('online', online);
  await hub.listen();
  discovery = new Discovery(settings.tvId, settings.tvName, hub.port);
  discovery.start();
  // Without this, the TV stops the service soon after the app closes.
  service.activityManager.create('airtv', () => {});
  return { hub, config: settings, positions, library, local, saveConfig: () => void store.save('config', settings) };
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

/** Registers a method that answers with a promise. */
function method(name: string, work: (parts: Running, payload: any) => Promise<object | void> | object | void): void {
  service.register(name, async (message) => {
    try {
      const reply = await work(await ready(), message.payload ?? {});
      message.respond({ returnValue: true, ...reply });
    } catch (error) {
      log(`${name} failed: ${errorName(error)}`);
      const reason = error instanceof TorBoxError || error instanceof TwitchError ? error.reason : undefined;
      const code = error instanceof StremioError ? error.code : errorName(error);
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

/** Starts a video that the TV already knows, with a link it asks for itself. */
method('open', async ({ hub, config, positions }, { file, title, folder, position, srt, next, source, audio, subtitle }) => {
  const channel = twitchChannel(file);
  const link = channel ? await twitch.address(channel) : await torbox.link(file, config.torboxKey);
  const known = positions.get(file);
  const handoff: Handoff = {
    file,
    link,
    title: known?.title ?? title ?? '',
    folder: known?.folder ?? folder ?? '',
    position: position ?? (known && !known.watched ? known.position : 0),
    duration: known?.duration ?? 0,
    audio: Number.isInteger(audio) ? Number(audio) : known?.extras?.audio ?? 0,
    subtitle: typeof subtitle === 'string' ? subtitle : known?.extras?.subtitle ?? 'off',
    srt: known?.extras?.srt ?? srt ?? [],
    next: next ?? known?.extras?.next ?? [],
    tracks: known?.extras?.tracks ?? NO_TRACKS,
    deviceName: known?.device ?? '',
    source: source ?? config.sources?.[file],
  };
  hub.playing(handoff);
  return { handoff };
});

/** The library, a few titles at a time, because it can be too large for one reply. */
method('library', ({ library }, { from }) => library.page(Number(from) || 0));

/** The titles added by hand, a few at a time, and which library this TV shows. */
method('local', ({ local }, { from }) => local.page(Number(from) || 0));

/** Adds a title to the local library, or removes it. Nothing changes in TorBox. */
method('keep', async ({ hub, library }, { title, isIn }) => {
  const id = localId(title?.id);
  if (!id) return;
  if (!isIn) return hub.keep({ ...title, id }, false);
  // Trakt only gives the name of a show. Anything else has its picture, and does not have to wait.
  const known = title.poster && title.genres ? title : { ...title, ...(await movies.title(id, library.movieKey)) };
  hub.keep({ ...known, id }, true);
  // A list in Explore does not say what a title is about, which is one of the filters.
  if (!known.themes) void movies.title(id, library.movieKey).then((details) => details && hub.learn(id, details));
});

method('showLibrary', ({ hub }, { source }) => hub.showLibrary(source === 'torbox' ? 'torbox' : 'local'));

/** Marks files as watched or not, in this order, so that the last one is the newest. */
method('mark', ({ hub }, { files, watched }) => hub.mark(files, !!watched));

/** Removes the next episode of a show from Continue Watching. */
method('hideNext', ({ hub }, { show }) => hub.hideNext(Number(show)));

method('watched', ({ positions }) => ({ watched: positions.all() }));

/** What The Movie Database knows about a title, and about one of its seasons. */
method('about', async ({ library }, { id, season }) => ({ about: await movies.about(id, season, library.movieKey) }));

/** The parts of a video that can be skipped. A video that came from an addon has its title in the saved sources. */
method('skips', async ({ library, config }, { file, link, duration }) => {
  const id = String(file);
  const item = library.item(id) ?? itemOf(config.sources?.[id]);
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
method('next', async ({ library, config }, { file }) => {
  const item = library.item(String(file)) ?? itemOf(config.sources?.[String(file)]);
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
method('addons', ({ config }) => ({ addons: config.stremio ?? [] }));

/** Checks a new addon's address and name, and keeps it. Returns the addon's name. */
method('addAddon', async ({ config, saveConfig }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  if (!normalized) throw new StremioError('badUrl');
  const existing = (config.stremio ?? []).find((addon) => addon.address === normalized);
  if (existing?.name) return { address: normalized, name: existing.name };
  const name = await manifestName(normalized);
  config.stremio = [...(config.stremio ?? []).filter((addon) => addon.address !== normalized), { address: normalized, name }];
  saveConfig();
  return { address: normalized, name };
});

/** Forgets an addon. */
method('removeAddon', ({ config, saveConfig }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  config.stremio = (config.stremio ?? []).filter((addon) => addon.address !== normalized);
  saveConfig();
});

/** Asks an addon for its manifest again, to show its name or why it did not answer. */
method('testAddon', async ({ config, saveConfig }, { address }) => {
  const normalized = normalizeAddon(String(address ?? ''));
  if (!normalized) throw new StremioError('badUrl');
  const name = await manifestName(normalized);
  const found = (config.stremio ?? []).find((addon) => addon.address === normalized);
  if (found) found.name = name;
  saveConfig();
  return { name };
});

/** The streams the addons offer for one title, with what went wrong for each. */
method('streams', async ({ config, library }, { id, season, episode }) => {
  const addons = config.stremio ?? [];
  if (!addons.length) return { streams: [], problems: [] };
  const imdb = await movies.imdb(String(id ?? ''), library.movieKey);
  const [, kind, number] = /^(movie|show):(\d+)(?:@\d+)?$/.exec(String(id ?? '')) ?? [];
  if (!number) return { streams: [], problems: [] };
  const { streams, problems } = await allStreams(
    addons,
    number,
    kind === 'show' ? 'show' : 'movie',
    Number.isInteger(season) ? Number(season) : undefined,
    Number.isInteger(episode) ? Number(episode) : undefined,
    imdb,
  );
  return { streams, problems };
});

/** Adds a chosen stream to TorBox, waits for its video, and starts it with a link the TV asks for. */
method('playStream', async ({ config, hub, positions }, { stream, title, id, name, season, episode, audio, subtitle }: {
  stream: StreamOffer;
  id?: string;
  title?: string;
  name?: string;
  season?: number;
  episode?: number;
  audio?: number;
  subtitle?: string;
}) => {
  if (!stream || typeof stream.magnet !== 'string' || typeof stream.hash !== 'string' || !/^[a-f0-9]{40}$/i.test(stream.hash)) {
    throw Object.assign(new Error('bad stream'), { code: 'BAD_STREAM' });
  }
  if (!config.torboxKey) throw new TorBoxError('noKey', 'NO_KEY');
  const playable = await addStream(torbox, stream, config.torboxKey);
  const file = `torrent:${playable.torrent.id}:${playable.file.id}`;
  const link = await torbox.link(file, config.torboxKey);
  // A video that was played before carries on from where it was left.
  const known = positions.get(file);
  const source: StreamSource | undefined = /^(movie|show):\d+(?:@\d+)?$/.test(String(id ?? ''))
    ? { id: String(id), name: name || title || playable.torrent.name, kind: String(id).startsWith('show:') ? 'show' : 'movie',
      season: Number.isInteger(season) ? Number(season) : undefined, episode: Number.isInteger(episode) ? Number(episode) : undefined, provider: stream.addon || undefined }
    : undefined;
  const handoff: Handoff = {
    file,
    link,
    title: title || playable.file.name.split('/').pop() || stream.title,
    folder: playable.torrent.name,
    position: known && !known.watched ? known.position : 0,
    duration: known?.duration ?? 0,
    audio: Number.isInteger(audio) ? Number(audio) : known?.extras?.audio ?? 0,
    subtitle: typeof subtitle === 'string' ? subtitle : known?.extras?.subtitle ?? 'off',
    srt: known?.extras?.srt ?? [],
    next: [],
    tracks: known?.extras?.tracks ?? NO_TRACKS,
    deviceName: known?.device ?? '',
    source,
  };
  hub.playing(handoff);
  return { handoff };
});

/** Titles to look around in, whether or not they are in TorBox. */
method('explore', ({ library }, { query, page }) => movies.explore(query, Number(page) || 1, library.movieKey));

/** Gives a new link if the old one is refused. */
method('renew', async ({ config }, { file, link }) => {
  const channel = twitchChannel(file);
  if (channel) return { refused: true, link: await twitch.address(channel) };
  if (!(await torbox.isRefused(link))) return { refused: false };
  return { refused: true, link: await torbox.link(file, config.torboxKey) };
});

/** The text of a separate subtitle file, or of one found online. */
method('subtitles', async ({ config }, { file }) => {
  const web = readWebSubtitle(String(file));
  return { text: web ? await subtitles.text(web.file) : await torbox.subtitles(file, config.torboxKey) };
});

/** English subtitles for the movie or episode in a video, best first. */
method('findSubtitles', async ({ library, config }, { file, link, folder, duration }) => {
  const id = String(file);
  const item = library.item(id) ?? itemOf(config.sources?.[id]);
  const imdb = item && (await movies.imdb(`${item.kind}:${item.number}`, library.movieKey));
  const name = library.title(id)?.files.find((other) => other.file === id)?.name ?? String(folder ?? '');
  return { found: await subtitles.find(item, imdb, { file: id, link: String(link ?? ''), name, duration: Number(duration) || 0 }) };
});

method('log', () => ({ events: recentEvents() }));
