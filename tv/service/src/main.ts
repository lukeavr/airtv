import { randomBytes } from 'crypto';
import Service, { type Message } from 'webos-service';
import type { AppEvent } from '../../../shared/internal';
import { type Handoff, NO_TRACKS } from '../../../shared/protocol';
import { version } from '../../app/static/appinfo.json';
import { createCertificate } from './certificate';
import { Discovery } from './discovery';
import { Hub } from './hub';
import { Library } from './library';
import { errorName, log, recentEvents } from './log';
import { MovieDatabase } from './moviedb';
import { Positions } from './positions';
import { Skips } from './skips';
import { type Config, DatabaseStore } from './store';
import { TorBox, TorBoxError } from './torbox';
import { Trakt } from './trakt';

const service = new Service('app.airtv.tv.service');
const torbox = new TorBox(process.env.AIRTV_TORBOX);
const skips = new Skips(process.env.AIRTV_SKIPS);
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
      ...(await createCertificate()),
    };
    await store.save('config', config);
  }
  const settings = config;
  const positions = new Positions(store, saved);
  const library = new Library(store, saved);
  let discovery: Discovery | undefined;
  const hub = new Hub(
    settings,
    positions,
    library,
    store.kind,
    version,
    () => void store.save('config', settings),
    (name) => discovery?.rename(name),
  );
  const stand = process.env.AIRTV_TRAKT;
  hub.trakt = new Trakt(store, saved, () => hub.look(), () => hub.traktChanged(), stand, stand);
  await hub.listen();
  discovery = new Discovery(settings.tvId, settings.tvName, hub.port);
  discovery.start();
  // Without this, the TV stops the service soon after the app closes.
  service.activityManager.create('airtv', () => {});
  return { hub, config: settings, positions, library };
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
      const reason = error instanceof TorBoxError ? error.reason : undefined;
      message.respond({ returnValue: false, errorCode: errorName(error), reason });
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
method('open', async ({ hub, config, positions }, { file, title, folder, position, srt, next }) => {
  const link = await torbox.link(file, config.torboxKey);
  const known = positions.get(file);
  const handoff: Handoff = {
    file,
    link,
    title: known?.title ?? title ?? '',
    folder: known?.folder ?? folder ?? '',
    position: position ?? (known && !known.watched ? known.position : 0),
    duration: known?.duration ?? 0,
    audio: known?.extras?.audio ?? 0,
    subtitle: known?.extras?.subtitle ?? 'off',
    srt: known?.extras?.srt ?? srt ?? [],
    next: next ?? known?.extras?.next ?? [],
    tracks: known?.extras?.tracks ?? NO_TRACKS,
    deviceName: known?.device ?? '',
  };
  hub.playing(handoff);
  return { handoff };
});

/** The library, a few titles at a time, because it can be too large for one reply. */
method('library', ({ library }, { from }) => library.page(Number(from) || 0));

/** Marks files as watched or not, in this order, so that the last one is the newest. */
method('mark', ({ hub }, { files, watched }) => hub.mark(files, !!watched));

method('watched', ({ positions }) => ({ watched: positions.all() }));

/** What The Movie Database knows about a title, and about one of its seasons. */
method('about', async ({ library }, { id, season }) => ({ about: await movies.about(id, season, library.movieKey) }));

/** The parts of a video that can be skipped. */
method('skips', async ({ library }, { file, duration }) => ({ parts: await skips.parts(library.item(String(file)), Number(duration)) }));

/** Titles to look around in, whether or not they are in TorBox. */
method('explore', ({ library }, { query, page }) => movies.explore(query, Number(page) || 1, library.movieKey));

/** Gives a new link if the old one is refused. */
method('renew', async ({ config }, { file, link }) => {
  if (!(await torbox.isRefused(link))) return { refused: false };
  return { refused: true, link: await torbox.link(file, config.torboxKey) };
});

method('subtitles', async ({ config }, { file }) => ({ text: await torbox.subtitles(file, config.torboxKey) }));

method('log', () => ({ events: recentEvents() }));
