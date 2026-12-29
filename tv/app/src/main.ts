import type { AppEvent, AppReport, Card, FoundSubtitle, SkipPart } from '../../../shared/internal';
import type { Control, FailReason, FileRef, Handoff, Subtitle, Track } from '../../../shared/protocol';
import { AUTO_SUBTITLE, moveSubtitle, readWebSubtitle } from '../../../shared/subtitles';
import { languageName } from './filters';
import { showLook } from './look';
import { ProfileScreens, avatar } from './profiles';
import { LibraryScreens, type PlayRequest, type StreamRequest } from './library';
import { askFor, call, SERVICE, subscribe } from './luna';
import { Player } from './player';
import { type Place } from './titles';
import { button, clock, type Direction, el, icon, moveFocus, timeLeft } from './ui';

type Screen = 'ready' | 'pairing' | 'player' | 'next' | 'error' | 'adding' | 'streams' | 'who' | 'profiles';

const SKIP = 10;
const LONG_SKIP = 30;
const PANEL_TIME = 5000;
/** Seconds. The skip button goes away just before the part ends by itself. */
const OFFER_TAIL = 2;
/** How long a message about subtitles stays. */
const NOTE_TIME = 5000;
/** How far one press moves subtitles found online, in seconds. */
const SUBTITLE_STEP = 0.25;
const NEXT_TIME = 5 * 60 * 1000;
/** How long OK is held before it means something else than a press. */
const HOLD_TIME = 700;
/** The first screen shows up after this long, even without an answer about the library. */
const START_LIMIT = 8000;
/** An iPad or iPhone that opened AirTV to hand over a video has this long before the question who is watching. */
const HANDOVER_TIME = 20000;

const KEYS: Record<number, string> = {
  13: 'ok', 37: 'left', 38: 'up', 39: 'right', 40: 'down', 461: 'back', 27: 'back',
  415: 'play', 19: 'pause', 413: 'stop', 412: 'rewind', 417: 'forward',
};

const PROBLEMS: Record<FailReason, string> = {
  format: 'The TV could not play this video.',
  link: 'TorBox did not give a working link.',
  gone: 'This video is no longer in TorBox.',
  noKey: 'Connect your iPad or iPhone once more, so the TV can use TorBox.',
  torbox: 'TorBox is not responding.',
  appClosed: 'The TV could not play this video.',
  noCache: 'This torrent is not cached in TorBox.',
  refused: 'TorBox did not take this torrent.',
  cancelled: 'Adding to Torbox was cancelled.',
  offline: 'This channel is not live.',
  twitch: 'Twitch did not give a stream. Try again, or open the Twitch app.',
  ended: 'The addon’s link does not lead to the video any more. Choose a stream again.',
  waiting: 'The debrid service is still fetching this video. Try again in a few minutes, or choose another stream.',
  // These two are only for the iPad or iPhone that handed over.
  busy: 'The TV could not play this video.',
  noProfile: 'The TV could not play this video.',
};

const stage = document.getElementById('stage')!;
const cueLine = document.getElementById('cue')!;

let screen: Screen = 'ready';
let tvName = '';
let cards: Card[] = [];
let code: string | null = null;
let retry: () => void = () => {};
let problem: FailReason = 'format';
/** The title whose addon link could not be opened, so that another stream can be chosen. */
let failedLink: { file: string; name: string } | undefined;
let serviceFailed = false;
/** What is being added to TorBox, for the adding screen. */
let addingTitle = '';
/** The chosen stream is a link from its addon, and does not go to TorBox. */
let isLinkOpening = false;
/** Until the library is here, or it is certain that there is none, the screen shows only the app's icon. */
let isStarting = true;
let startTimer = 0;
/** The question who is watching has been asked, or was not needed. Coming back while AirTV is still running does not ask again. */
let hasAsked = false;
let askTimer = 0;
/** The profile that the video in the player was started for. */
let playingFor = '';

let panelOpen = false;
let menu: 'audio' | 'subtitles' | 'skiptimes' | null = null;
let panelTimer = 0;
let nextTimer = 0;
/** Where a held skip has got to. The video moves there when the button is let go. */
let skipTarget: number | null = null;
let skipTimer = 0;

/** English subtitles found online for a video. */
let foundSubtitles: { file: string; list: FoundSubtitle[] } | undefined;
let note = '';
let noteTimer = 0;

/** The intro, recap and credits of this video. */
let parts: SkipPart[] = [];
let partsAskedFor = '';
/** The part that plays now, when it can be skipped. */
let offer: SkipPart | undefined;
let offerUntil = 0;
let offerShown = false;
/** An episode with a later one at The Movie Database shows Next episode even when it has no part to offer. */
let nextOnlyOffer = false;
/** What The Movie Database lists after this episode: `known` is false when it could not be read. */
let nextInfo: { file: string; known: boolean; next?: Place } | undefined;
let nextAskedFor = '';

const profiles = new ProfileScreens(stage, () => show('ready'));

/** Each profile gets screens of its own, so that nothing of another one can stay behind in them. */
function makeLibrary(): LibraryScreens {
  const made: LibraryScreens = new LibraryScreens(
    stage,
    (request) => void openFile(request),
    () => {
      if (made !== library) return;
      isStarting = false;
      if (screen === 'ready' && !code) draw();
    },
    (request) => void addStream(request),
    () => void refresh(),
    openProfiles,
  );
  return made;
}

let library = makeLibrary();

function openProfiles(): void {
  profiles.open('list');
  show('profiles');
}

/** Asks who is watching. */
function ask(): void {
  clearTimeout(askTimer);
  // The service has not answered yet, and its first answer asks.
  if (!profiles.current) return;
  hasAsked = true;
  if (profiles.all.length < 2 || screen !== 'ready') return;
  profiles.open('who');
  show('who');
}

/** Another profile is on the screen now. The service has already saved where the video was. */
function changeProfile(): void {
  library.close();
  library = makeLibrary();
  player.stop();
  forgetParts();
  showNote('');
  foundSubtitles = undefined;
  cards = [];
  retry = () => {};
  panelOpen = false;
  menu = null;
  clearTimeout(nextTimer);
  waitForLibrary();
  screen = 'ready';
}

/** The icon stays until the library is here, but not forever. */
function waitForLibrary(): void {
  isStarting = true;
  clearTimeout(startTimer);
  startTimer = window.setTimeout(() => {
    isStarting = false;
    if (screen === 'ready') draw();
  }, START_LIMIT);
}

/** Whether an iPad or iPhone opened AirTV, to start a video in it. */
function isHandover(): boolean {
  try {
    return JSON.parse((window.webOSSystem ?? window.PalmSystem)?.launchParams || '{}').handover === true;
  } catch {
    return false;
  }
}

/**
 * Reloads the TV's library and Trakt history through the paired iPad or iPhone, with a new snapshot when it answers.
 * The Explore lists are fetched again too, and the Movie Database title details are kept.
 */
async function refresh(): Promise<void> {
  library.note = '';
  if (screen === 'ready' && !code) draw();
  const { current } = profiles;
  const reply = await call(`${SERVICE}/refresh`);
  if (current !== profiles.current) return;
  library.refreshExplore();
  if (screen !== 'ready' || code) return;
  library.note = reply.returnValue && reply.devices ? '' : reply.returnValue ? 'Connect your iPad or iPhone to refresh the library.' : 'The TV service is not responding.';
  draw();
}

// Telling the service

function report(extra: Partial<AppReport> = {}): void {
  const body: AppReport = { visible: !document.hidden, state: player.state, profile: player.job && playingFor, ...extra };
  void call(`${SERVICE}/report`, { report: body });
}

const player = new Player(document.getElementById('video')!, {
  changed() {
    report();
    if (screen === 'player') drawPlayer();
  },
  started(position, loadTime) {
    if (player.job) report({ started: { file: player.job.file, position, loadTime } });
    void askForParts();
    void askForNextEpisode();
    showPanel();
  },
  failed(reason) {
    if (player.job) report({ failed: { file: player.job.file, reason } });
    problem = reason;
    const { job } = player;
    retry = () => job && openFile({ file: job.file, title: job.title, next: job.next });
    show('error');
  },
  ended() {
    if (player.job?.next.length) show('next');
    else stop();
  },
  cue(text) {
    cueLine.textContent = text;
  },
  searched(found) {
    if (found?.length && player.job) foundSubtitles = { file: player.job.file, list: found };
    showNote(!found ? 'English subtitles could not be loaded.' : !found.length ? 'No English subtitles were found.' : found[0].isSynced ? '' : 'These subtitles may not be in time. Move them in the subtitles menu.');
  },
});

setInterval(() => {
  if (player.status === 'playing' || player.status === 'buffering') report();
  if (screen === 'player') {
    drawTimes();
    void askForParts();
  }
  updateOffer();
}, 1000);

// Actions

function begin(handoff: Handoff, profile = profiles.current): void {
  panelOpen = false;
  menu = null;
  skipTarget = null;
  forgetParts();
  library.leave();
  show('player');
  playingFor = profile;
  player.open(handoff);
}

/** Starts a video with a link that the TV asks TorBox for. */
async function openFile(request: FileRef & Partial<PlayRequest>): Promise<void> {
  player.stop();
  forgetParts();
  show('player');
  const { current } = profiles;
  const reply = await call(`${SERVICE}/open`, { folder: '', ...request });
  if (screen !== 'player' || player.job || current !== profiles.current) return;
  if (reply.returnValue) return begin(reply.handoff);
  problem = reply.reason ?? 'torbox';
  retry = () => void openFile(request);
  failedLink = { file: request.file, name: request.folder || request.title };
  show('error');
}

/** Asks the addons again, for a title whose link leads nowhere. */
function streamButton(): HTMLElement | undefined {
  const failed = failedLink;
  if (!failed || (problem !== 'ended' && problem !== 'waiting')) return undefined;
  const again = library.streamsFor(failed.file, failed.name);
  return again && button('pill', () => (stop(), again()), 'Choose another stream');
}

/** Says something over the video for a moment. */
function showNote(text: string): void {
  clearTimeout(noteTimer);
  note = text;
  if (text) noteTimer = window.setTimeout(() => showNote(''), NOTE_TIME);
  if (screen === 'player') drawPlayer();
}

function playNext(): void {
  const [following, ...rest] = player.job?.next ?? [];
  // Credits can start before the part of the video from which it counts as watched.
  if (following && offer && leadsOn(offer)) player.endEarly();
  if (following) void openFile({ ...following, next: rest, ...carriedTracks() });
}

/**
 * The tracks chosen for this video, which the next episode carries on with. A separate subtitle file belongs to this video only,
 * and one found online is looked for again.
 */
function carriedTracks(): { audio: number; subtitle?: string } {
  const { audio, subtitle } = player;
  return { audio, subtitle: subtitle.startsWith('srt:') ? undefined : subtitle.startsWith('web:') ? AUTO_SUBTITLE : subtitle };
}

/**
 * Plays the next episode The Movie Database lists: from TorBox when the library has it, else from the addons, where the
 * stream of the addon playing now is taken straight away when it has one. Without any, the next video in the library plays.
 */
function playNextEpisode(): void {
  const job = player.job;
  if (!job) return;
  const info = nextInfo?.file === job.file ? nextInfo : undefined;
  // The Movie Database could not be read, so the library's next episode counts, as it did before.
  if (!info?.known) return playNext();
  const place = info.next;
  if (!place) return;
  const title = library.titleFor(job.file, job.source);
  if (!title) return playNext();
  const found = library.nextEpisode(title, place, job.file);
  if (found) {
    if (offer || nextOnlyOffer) player.endEarly();
    void openFile({ file: found.file.file, title: found.file.title, folder: found.title.name, srt: found.file.srt, next: library.titles.following(found.file.file), ...carriedTracks() });
    return;
  }
  if (library.canAddon(title)) {
    // The end of the credits counts as watched while the next stream is chosen.
    screen = 'streams';
    if (offer || nextOnlyOffer) {
      player.pause();
      player.endEarly();
    }
    library.findStreams(title, place, undefined, { ...carriedTracks(), prefer: job.source?.provider });
    return;
  }
  playNext();
}

/** Adds a stream from a Stremio addon to TorBox and starts it when the TV has its video. */
async function addStream(request: StreamRequest): Promise<void> {
  player.stop();
  forgetParts();
  addingTitle = request.title;
  isLinkOpening = !!request.stream.link;
  show('adding');
  const { current } = profiles;
  const reply = await call(`${SERVICE}/playStream`, request);
  if (screen !== 'adding' || current !== profiles.current) return;
  if (reply.returnValue && reply.handoff) return begin(reply.handoff);
  problem = reply.reason ?? 'torbox';
  retry = () => void addStream(request);
  show('error');
}

function stop(): void {
  player.stop();
  // Leaving AirTV does not answer the question who is watching.
  show(screen === 'who' ? 'who' : 'ready');
}

function control({ action, value }: Control): void {
  // The remote's Next episode goes the same way as the credits button: The Movie Database first, then TorBox or the addons.
  if (action === 'next') return isEpisode() ? playNextEpisode() : playNext();
  if (action === 'stop') return stop();
  if (action === 'play') player.play();
  if (action === 'pause') player.pause();
  if (action === 'live') player.goLive();
  if (action === 'quality' && typeof value === 'string') player.setQuality(value);
  if (action === 'seek' && typeof value === 'number') player.seek(value);
  if (action === 'audio' && typeof value === 'number') player.setAudio(value);
  if (action === 'subtitle' && typeof value === 'string') player.setSubtitle(value);
}

function skip(seconds: number): void {
  if (player.status === 'loading' || player.status === 'idle' || player.isLive) return;
  skipTarget = Math.max(0, Math.min((skipTarget ?? player.position) + seconds, player.duration || Infinity));
  if (!panelOpen) {
    // The arrows go on skipping, and do not start from the skip button.
    (document.activeElement as HTMLElement | null)?.blur();
    showPanel(false);
  }
  drawTimes();
  // Some remotes do not report letting go, so the skip also happens after a short pause.
  clearTimeout(skipTimer);
  skipTimer = window.setTimeout(finishSkip, 600);
}

function finishSkip(): void {
  clearTimeout(skipTimer);
  if (skipTarget === null) return;
  player.seek(skipTarget);
  skipTarget = null;
  hidePanelSoon();
}

// Skipping an intro, a recap or the credits

const OFFERS: Record<SkipPart['kind'], string> = { recap: 'Skip recap', intro: 'Skip intro', preview: 'Skip preview', credits: 'Skip credits' };

function forgetParts(): void {
  parts = [];
  partsAskedFor = '';
  offer = undefined;
  offerShown = false;
  nextOnlyOffer = false;
  nextInfo = undefined;
  nextAskedFor = '';
}

async function askForParts(): Promise<void> {
  const file = player.job?.file;
  const duration = player.duration;
  if (!file || file === partsAskedFor || !(duration > 0)) return;
  partsAskedFor = file;
  const reply = await call(`${SERVICE}/skips`, { file, link: player.job?.link, duration });
  if (player.job?.file !== file || partsAskedFor !== file) return;
  parts = reply.parts ?? [];
  updateOffer();
  if (screen === 'player' && (menu === 'skiptimes' || isOffering() !== offerShown)) {
    drawPlayer();
    // The skip-times menu can have opened before the times arrived; its first row takes the focus then.
    if (menu === 'skiptimes' && !stage.querySelector('.menu')?.contains(document.activeElement)) stage.querySelector<HTMLElement>('.menu .item')?.focus();
  }
}

/** Asks The Movie Database, through the service, whether a show has an episode after this one. */
async function askForNextEpisode(): Promise<void> {
  const file = player.job?.file;
  if (!file || file === nextAskedFor || player.isLive) return;
  nextAskedFor = file;
  const reply = await call(`${SERVICE}/next`, { file });
  if (player.job?.file !== file || nextAskedFor !== file) return;
  nextInfo = reply.returnValue ? { file, known: !!reply.known, next: reply.next } : { file, known: false };
  if (screen === 'player') {
    updateOffer();
    drawPlayer();
  }
}

function updateOffer(): void {
  const { position } = player;
  const isPlaying = screen === 'player' && (player.status === 'playing' || player.status === 'paused');
  const now = isPlaying ? parts.filter(({ start, end }) => start <= position && position < end - OFFER_TAIL).pop() : undefined;
  // At the very end of a movie or folder video there is only the next video to go to. An episode's credits never go away.
  const hide = !!now?.isLast && !leadsOn(now) && !(now.kind === 'credits' && isEpisode());
  const next = hide ? undefined : now;
  const changed = next !== offer || (next?.kind !== offer?.kind) || (next?.start !== offer?.start);
  if (changed) {
    offer = next;
    offerUntil = Number.POSITIVE_INFINITY;
  }
  const info = nextInfo?.file === player.job?.file ? nextInfo : undefined;
  const nextOnly = isPlaying && !next && isEpisode() && !!info?.known && !!info.next;
  const nextOnlyChanged = nextOnly !== nextOnlyOffer;
  if (nextOnlyChanged) {
    nextOnlyOffer = nextOnly;
    offerUntil = Number.POSITIVE_INFINITY;
  }
  if ((changed || nextOnlyChanged || offerShown !== isOffering()) && screen === 'player') drawPlayer();
}

const isEpisode = () => !!player.job && (library.titles.isEpisode(player.job.file) || player.job.source?.kind === 'show');

/**
 * The credits of an episode lead to the next one when The Movie Database lists it, and to the library's next episode when
 * it cannot be read. Otherwise the next video comes only when nothing is left of this one.
 */
function leadsOn(part: SkipPart): boolean {
  const job = player.job;
  if (!job) return false;
  const episode = isEpisode();
  const info = nextInfo?.file === job.file ? nextInfo : undefined;
  if (episode && info?.known) {
    if (!info.next) return false;
    return part.isLast || part.kind === 'credits';
  }
  return job.next.length > 0 && (part.isLast || (part.kind === 'credits' && episode));
}

const isOffering = () => !!offer && !menu && (panelOpen || Date.now() < offerUntil);
/** Next episode without a skip part follows the panel, unlike the skip buttons. */
const isOfferingNext = () => nextOnlyOffer && !menu && panelOpen;

function takeOffer(): void {
  if (!offer) {
    if (!nextOnlyOffer) return;
    player.endEarly();
    return playNextEpisode();
  }
  if (leadsOn(offer)) return isEpisode() ? playNextEpisode() : playNext();
  player.seek(offer.end);
  updateOffer();
  if (panelOpen) stage.querySelector<HTMLElement>('[data-id="pause"]')?.focus();
}

// Screens

function show(next: Screen): void {
  if ((screen === 'ready' && next !== 'ready') || screen === 'streams') library.leave();
  screen = next;
  clearTimeout(nextTimer);
  if (next === 'next') nextTimer = window.setTimeout(stop, NEXT_TIME);
  draw();
}

function draw(): void {
  document.body.className = screen;
  if (code) return drawPairing(code);
  if (screen === 'ready') drawReady();
  if (screen === 'player') drawPlayer();
  if (screen === 'next') drawNext();
  if (screen === 'error') drawError();
  if (screen === 'adding') drawAdding();
  if (screen === 'who' || screen === 'profiles') profiles.draw();
}

/** The wait while a chosen stream is added to TorBox. */
function drawAdding(): void {
  replace(
    el(
      'main',
      'page centred',
      el('div', 'headline', el('span', 'spinner'), el('h1', '', isLinkOpening ? 'Opening the stream, please wait.' : 'Adding to Torbox, please wait.'), el('p', '', addingTitle)),
    ),
  );
}

function replace(...children: (Node | string)[]): void {
  stage.replaceChildren(...children);
  stage.querySelector<HTMLElement>('[data-first]')?.focus();
}

function first(node: HTMLElement): HTMLElement {
  node.dataset.first = '';
  return node;
}

/** The app's icon, large. The TV shows the same picture while it opens AirTV. */
function bigIcon(): HTMLElement {
  const node = el('img', 'big-icon');
  node.src = 'symbol.svg';
  node.alt = 'Loading';
  return node;
}

function drawReady(): void {
  if (!library.isEmpty) return library.draw();
  if (isStarting && !serviceFailed) return replace(el('div', 'waiting', bigIcon()));
  const at = Math.max(0, Array.from(stage.querySelectorAll('.card')).indexOf(document.activeElement!));
  const row = cards.map((card, index) => {
    const share = card.duration ? card.position / card.duration : 0;
    const fill = el('span', 'fill');
    fill.style.width = `${share * 100}%`;
    const node = button(
      'card',
      () => void openFile({ file: card.file, title: card.title }),
      el('span', 'name', card.title),
      el('span', 'progress', el('span', 'left', card.duration ? timeLeft(card.duration - card.position) : clock(card.position)), el('span', 'track', fill)),
    );
    return index === Math.min(at, cards.length - 1) ? first(node) : node;
  });
  const { active } = profiles;
  const hint = serviceFailed
    ? 'AirTV could not start fully. Close it and open it again.'
    : active && !active.devices.length
    ? profiles.all.length > 1
      ? `No iPhone or iPad is linked to ${active.name} yet. In AirTV on that device, open Settings, TV, add this TV, and choose ${active.name}.`
      : 'Open AirTV on your iPad or iPhone, go to Settings, TV, and add this TV. Both have to be on the same network.'
    : 'Start a video on your iPad or iPhone, then tap the TV icon.';
  const icon = active && button('whose', openProfiles, avatar(active));
  icon?.setAttribute('aria-label', `Profile: ${active!.name}`);
  replace(
    el(
      'main',
      'page',
      el('header', '', el('span', 'brand', 'AirTV'), el('span', 'quiet', tvName), icon),
      el('div', 'headline', el('h1', '', 'Ready to play'), el('p', '', hint)),
      el('section', '', ...(cards.length ? [el('h2', '', 'Continue Watching'), el('div', 'cards', ...row)] : [])),
    ),
  );
}

function drawPairing(digits: string): void {
  document.body.className = 'pairing';
  const boxes = (part: string) => el('div', 'group', ...Array.from(part).map((digit) => el('span', 'digit', digit)));
  const shown = el('div', 'code', boxes(digits.slice(0, 3)), boxes(digits.slice(3)));
  shown.setAttribute('role', 'img');
  shown.setAttribute('aria-label', `Code ${Array.from(digits).join(' ')}`);
  replace(
    el(
      'main',
      'page centred',
      el('div', 'headline', el('h1', '', 'Enter this code on your iPad or iPhone'), el('p', '', 'You only need to do this once for each device.')),
      shown,
      first(button('pill', () => void call(`${SERVICE}/cancelPairing`), 'Cancel')),
    ),
  );
}

function drawNext(): void {
  const following = player.job?.next[0];
  replace(
    el(
      'main',
      'page centred',
      el('div', 'headline', el('p', '', isEpisode() ? 'Next episode' : 'Next in this folder'), el('h1', '', following?.title ?? '')),
      el('div', 'row', first(button('pill', playNext, 'Play next')), button('pill', stop, 'Back')),
    ),
  );
}

function drawError(): void {
  replace(
    el(
      'main',
      'page centred',
      el('h1', '', PROBLEMS[problem] ?? PROBLEMS.format),
      el('div', 'row', first(button('pill', () => retry(), 'Try again')), streamButton(), button('pill', stop, 'Back')),
    ),
  );
}

// Player screen

const shares = () => {
  const position = skipTarget ?? player.position;
  return { position, duration: player.duration, share: player.duration ? position / player.duration : 0 };
};

function drawPlayer(): void {
  if (code) return;
  const { job } = player;
  const waiting = !job || player.status === 'loading' || player.status === 'buffering';
  const focus = (document.activeElement as HTMLElement | null)?.dataset.id;
  const nodes: Node[] = [];
  if (waiting) {
    const loading = player.status !== 'buffering';
    // A pause in the middle of a video keeps its picture, so only the start shows the icon.
    nodes.push(el('div', loading ? 'waiting start' : 'waiting', loading ? bigIcon() : el('span', 'spinner'), loading && el('span', 'name', job?.title ?? '')));
  }
  if (note) nodes.push(el('div', 'note', note));
  if (panelOpen && job && !(player.status === 'loading')) nodes.push(drawPanel(job));
  offerShown = isOffering() || isOfferingNext();
  if (offerShown) {
    const label = offer ? (leadsOn(offer) ? (isEpisode() ? 'Next episode' : 'Play next') : OFFERS[offer.kind]) : 'Next episode';
    const node = button(panelOpen ? 'offer above' : 'offer', takeOffer, label);
    node.dataset.id = 'offer';
    nodes.push(node);
  }
  stage.replaceChildren(...nodes);
  drawTimes();
  const again = focus && stage.querySelector<HTMLElement>(`[data-id="${focus}"]`);
  if (again) again.focus();
  // Without the panel, OK belongs to the button.
  else if (offerShown && !panelOpen) stage.querySelector<HTMLElement>('[data-id="offer"]')?.focus();
}

function drawPanel(job: Handoff): HTMLElement {
  const round = (id: string, label: string, name: 'audio' | 'subtitles' | 'skiptimes' | 'play' | 'pause' | 'live', press: () => void) => {
    const node = button('round', press, icon(name));
    node.dataset.id = id;
    node.setAttribute('aria-label', label);
    return node;
  };
  const paused = player.status === 'paused';
  const pause = round('pause', paused ? 'Play' : 'Pause', paused ? 'play' : 'pause', () => player.toggle());
  const heading = el('div', '', el('div', 'title', job.title), el('div', 'quiet', job.deviceName && `Continued from ${job.deviceName}`));
  if (player.isLive) {
    const live = round('live', 'Back to live', 'live', () => player.goLive());
    return el('div', 'panel', el('div', 'top', heading, el('div', 'row', live, pause)));
  }
  const scrub = button('scrub', () => player.toggle(), el('span', 'line', el('span', 'fill'), el('span', 'knob')));
  scrub.dataset.id = 'scrub';
  scrub.setAttribute('aria-label', 'Position');
  return el(
    'div',
    'panel',
    menu && drawMenu(job, menu),
    el(
      'div',
      'top',
      heading,
      el(
        'div',
        'row',
        round('audio', 'Audio', 'audio', () => openMenu('audio')),
        round('subtitles', 'Subtitles', 'subtitles', () => openMenu('subtitles')),
        round('skiptimes', 'Skip times', 'skiptimes', () => openMenu('skiptimes')),
        pause,
      ),
    ),
    el('div', 'times', el('span', 'now'), scrub, el('span', 'rest')),
  );
}

function drawTimes(): void {
  const { position, duration, share } = shares();
  const set = (name: string, text: string) => {
    const node = stage.querySelector(name);
    if (node) node.textContent = text;
  };
  set('.now', clock(position));
  set('.rest', duration ? `-${clock(duration - position)}` : '');
  const fill = stage.querySelector<HTMLElement>('.scrub .fill');
  const knob = stage.querySelector<HTMLElement>('.scrub .knob');
  if (fill) fill.style.width = `${share * 100}%`;
  if (knob) knob.style.left = `${share * 100}%`;
}

function trackName(track: Track | undefined, index: number): string {
  const language = track?.language ? languageName(track.language) : '';
  return [language, track?.name, track?.format].filter(Boolean).join(', ') || `Track ${index + 1}`;
}

const SKIP_NAMES: Record<SkipPart['kind'], string> = { recap: 'Recap', intro: 'Intro', preview: 'Preview', credits: 'Credits' };

function drawMenu(job: Handoff, kind: 'audio' | 'subtitles' | 'skiptimes'): HTMLElement {
  const item = (id: string, label: string, chosen: boolean, choose: () => void) => {
    const node = button(chosen ? 'item chosen' : 'item', () => {
      choose();
      closeMenu();
    }, label);
    node.dataset.id = `item-${id}`;
    if (chosen) node.setAttribute('aria-current', 'true');
    return node;
  };
  if (kind === 'skiptimes') {
    // Read-only: the times TheIntroDB has for this video, or that it has none. Choosing a row only closes the menu.
    const read = (id: string, label: string) => {
      const node = button('item read', () => closeMenu(), label);
      node.dataset.id = id;
      return node;
    };
    const rows = parts.length
      ? parts.map((part, index) => read(`skip-${index}`, `${SKIP_NAMES[part.kind]} ${clock(part.start)}–${clock(part.end)}`))
      : [read('skip-none', 'No skip times found.')];
    return el('div', 'menu', ...rows);
  }
  const list: HTMLElement[] = [];
  if (kind === 'audio') {
    const known = job.tracks.audio.length ? job.tracks.audio : [undefined];
    known.forEach((track, index) => list.push(item(String(index), trackName(track, index), player.audio === index, () => player.setAudio(index))));
  } else {
    const add = (subtitle: Subtitle, label: string) =>
      list.push(item(subtitle, label, player.subtitle === subtitle, () => player.setSubtitle(subtitle)));
    add('off', 'Off');
    job.tracks.text.forEach((track, index) => add(`text:${index}`, trackName(track, index)));
    job.srt.forEach(({ file, title }) => add(`srt:${file}`, title));
    drawWebSubtitles(job, item, list);
  }
  return el('div', 'menu', ...list);
}

/** The English subtitles found online, or a way to find them, with buttons to move the one that is on. */
function drawWebSubtitles(job: Handoff, item: (id: string, label: string, chosen: boolean, choose: () => void) => HTMLElement, list: HTMLElement[]): void {
  const { subtitle } = player;
  const now = readWebSubtitle(subtitle);
  if (now) {
    // The menu stays open, so that the words can be moved a few steps while they are read.
    const move = (id: string, label: string, seconds: number) => {
      const node = button('item', () => {
        player.setSubtitle(moveSubtitle(player.subtitle, seconds));
        hidePanelSoon();
      }, label);
      node.dataset.id = id;
      return node;
    };
    list.push(move('subtitles-earlier', 'Show subtitles earlier', -SUBTITLE_STEP), move('subtitles-later', 'Show subtitles later', SUBTITLE_STEP));
  }
  const found = foundSubtitles?.file === job.file ? foundSubtitles.list : [];
  for (const { subtitle: other, release, isSynced } of found) {
    const isOn = readWebSubtitle(other)?.file === now?.file;
    list.push(item(other, ['English', isSynced && 'synced', release].filter(Boolean).join(', '), isOn, () => !isOn && player.setSubtitle(other)));
  }
  if (now && !found.some(({ subtitle: other }) => readWebSubtitle(other)?.file === now.file)) list.push(item('web', 'English, found online', true, () => {}));
  if (subtitle === AUTO_SUBTITLE) list.push(item(AUTO_SUBTITLE, 'Finding English subtitles…', true, () => {}));
  else if (!found.length) list.push(item(AUTO_SUBTITLE, now ? 'Find other English subtitles' : 'Find English subtitles', false, () => player.setSubtitle(AUTO_SUBTITLE)));
}

function showPanel(focus = true): void {
  panelOpen = true;
  if (screen !== 'player') return;
  drawPlayer();
  if (focus && !stage.contains(document.activeElement)) stage.querySelector<HTMLElement>('[data-id="pause"]')?.focus();
  hidePanelSoon();
}

function hidePanel(): void {
  panelOpen = false;
  menu = null;
  if (screen === 'player') drawPlayer();
}

function hidePanelSoon(): void {
  clearTimeout(panelTimer);
  panelTimer = window.setTimeout(() => {
    if (player.status === 'paused') hidePanelSoon();
    else hidePanel();
  }, PANEL_TIME);
}

function openMenu(kind: 'audio' | 'subtitles' | 'skiptimes'): void {
  menu = kind;
  drawPlayer();
  (stage.querySelector<HTMLElement>('.item.chosen') ?? stage.querySelector<HTMLElement>('.menu .item'))?.focus();
}

function closeMenu(): void {
  const kind = menu;
  menu = null;
  drawPlayer();
  stage.querySelector<HTMLElement>(`[data-id="${kind}"]`)?.focus();
}

// Remote

function playerKey(key: string): void {
  if (menu) {
    if (key === 'back') closeMenu();
    else if (key === 'ok') (document.activeElement as HTMLElement).click();
    else if (key === 'up' || key === 'down') moveFocus(stage.querySelector('.menu')!, key);
    return hidePanelSoon();
  }
  const id = (document.activeElement as HTMLElement | null)?.dataset.id;
  const focused = panelOpen && id !== undefined;
  switch (key) {
    case 'left':
    case 'right':
      if (!focused || id === 'scrub') skip(key === 'left' ? -SKIP : SKIP);
      else moveFocus(stage, key);
      break;
    case 'up':
      if (!focused) {
        showPanel(false);
        stage.querySelector<HTMLElement>(player.isLive ? '[data-id="pause"]' : '[data-id="audio"]')?.focus();
      } else moveFocus(stage, 'up');
      break;
    case 'down':
      if (focused && id !== 'scrub' && !player.isLive) stage.querySelector<HTMLElement>('[data-id="scrub"]')?.focus();
      else hidePanel();
      break;
    case 'ok':
      if (focused || (offerShown && id === 'offer')) (document.activeElement as HTMLElement).click();
      else {
        player.toggle();
        showPanel();
      }
      break;
    case 'back':
      if (panelOpen) hidePanel();
      else if (offerShown) {
        offerUntil = 0;
        drawPlayer();
      } else stop();
      return;
    case 'play':
      player.play();
      showPanel();
      break;
    case 'pause':
      player.pause();
      showPanel();
      break;
    case 'stop':
      return stop();
    case 'rewind':
      skip(-LONG_SKIP);
      break;
    case 'forward':
      skip(LONG_SKIP);
      break;
  }
  if (panelOpen) hidePanelSoon();
}

/** OK is being held on a button that does something else then. */
let held: { node: HTMLElement; timer: number; repeats: boolean } | null = null;

function pressOk(isRepeat: boolean): void {
  const node = document.activeElement as HTMLElement | null;
  if (held) held.repeats = held.repeats || isRepeat;
  else if (!isRepeat && screen === 'ready' && !code && node?.dataset.hold !== undefined) {
    const timer = window.setTimeout(() => {
      const wasHeld = held?.repeats;
      held = null;
      // Some remotes do not report letting go. Without repeats, this was a normal press.
      if (wasHeld) node.dispatchEvent(new Event('hold'));
      else node.click();
    }, HOLD_TIME);
    held = { node, timer, repeats: false };
  } else if (!isRepeat) node?.click();
}

function releaseOk(): void {
  if (!held) return;
  clearTimeout(held.timer);
  held.node.click();
  held = null;
}

function otherKey(key: string, isRepeat: boolean): void {
  const inLibrary = screen === 'ready' && !code && !library.isEmpty;
  if (key === 'ok') pressOk(isRepeat);
  else if (inLibrary && ['left', 'right', 'up', 'down'].includes(key)) library.move(key as Direction, isRepeat);
  // Holding Back goes back once. It used to go through every page and close AirTV.
  else if (key === 'back' && isRepeat) return;
  else if (inLibrary && key === 'back' && library.back()) return;
  else if (['left', 'right', 'up', 'down'].includes(key)) moveFocus(stage, key as Direction);
  else if (key === 'back') {
    if (code) void call(`${SERVICE}/cancelPairing`);
    else if (screen === 'who' || screen === 'profiles') return void (profiles.back() || window.close());
    else if (screen === 'ready') window.close();
    else stop();
  }
}

/** The addons' streams for the next episode are over the player. */
function streamsKey(key: string, isRepeat: boolean): void {
  if (key === 'ok') {
    pressOk(isRepeat);
    return afterStreams();
  }
  if (['left', 'right', 'up', 'down'].includes(key)) return library.move(key as Direction, isRepeat);
  if (key !== 'back' || isRepeat) return;
  // A slowly answering addon can answer after Back; the list is then closed again.
  library.back();
  afterStreams();
}

/** After a stream list has closed without a stream: back to the video, or to what follows when its credits counted as watched. */
function afterStreams(): void {
  if (screen !== 'streams' || library.showingStreams) return;
  // Back to the video, or to what comes after it when its credits already counted as watched.
  screen = 'player';
  if (player.status === 'ended') {
    if (player.job?.next.length) show('next');
    else stop();
  } else draw();
}

document.addEventListener('keydown', (event) => {
  const key = KEYS[event.keyCode];
  if (!key) return;
  // While typing, the letters and the arrows to the sides belong to the field. OK and down lead to what was found.
  const isTyping = document.activeElement instanceof HTMLInputElement;
  if (isTyping && (key === 'left' || key === 'right')) return;
  if (isTyping && key === 'ok' && screen === 'ready' && !code) {
    event.preventDefault();
    return library.move('down', false);
  }
  event.preventDefault();
  if (isTyping && key === 'ok' && screen !== 'ready') return void (event.repeat || profiles.save());
  if (screen === 'player' && !code) playerKey(key);
  else if (screen === 'streams' && !code) streamsKey(key, event.repeat);
  else otherKey(key, event.repeat);
});

document.addEventListener('keyup', (event) => {
  if (KEYS[event.keyCode] === 'ok') releaseOk();
  if (['left', 'right', 'rewind', 'forward'].includes(KEYS[event.keyCode])) finishSkip();
});

// Starting and leaving

document.addEventListener('visibilitychange', () => {
  // Leaving AirTV stops the video. The service saves the position first.
  if (document.hidden) stop();
  report();
});

document.addEventListener('webOSRelaunch', () => (window.webOSSystem ?? window.PalmSystem)?.activate?.());

function receive(message: AppEvent & { returnValue: boolean }): void {
  if (!message.returnValue) {
    serviceFailed = true;
    if (screen === 'ready') draw();
    return;
  }
  serviceFailed = false;
  switch (message.event) {
    case 'snapshot':
      if (profiles.current && profiles.current !== message.profile) changeProfile();
      profiles.all = message.profiles;
      profiles.current = message.profile;
      askFor(message.profile);
      ({ tvName, cards } = message);
      if (!hasAsked && !isHandover()) ask();
      Object.assign(library, { profile: profiles.active, cards, tvName, upNext: message.upNext, showsYouTube: message.youTube ?? false, twitch: message.twitch });
      library.setAddons(message.stremio ?? []);
      if (['ready', 'who', 'profiles'].includes(screen) && !code) draw();
      void library.refresh(message.library, message.local);
      break;
    case 'look':
      showLook(message.look);
      // The page of a title gains or loses its frosted picture.
      if (screen === 'ready' && !code) draw();
      break;
    case 'pairing':
      code = message.code;
      draw();
      break;
    case 'handoff':
      hasAsked = true;
      begin(message.handoff, message.profile);
      break;
    case 'control':
      control(message.control);
      break;
  }
}

draw();
waitForLibrary();
askTimer = window.setTimeout(() => hasAsked || ask(), HANDOVER_TIME);
subscribe(`${SERVICE}/events`, receive);
report();
