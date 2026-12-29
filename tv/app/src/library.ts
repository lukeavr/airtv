import type { About, Card, ExploreQuery, LibrarySource, LiveChannel, NextCard, ProfileCard, SeasonList, StreamFilter, TwitchCard } from '../../../shared/internal';
import type { FileRef, StremioAddon, StreamOffer, StreamSource, Title, TitleFile } from '../../../shared/protocol';
import { bestFirst, languageLine, linkedItem, SERVICES, startOf } from '../../../shared/streams';
import { hasMovies, type Provider, providerNote, PROVIDERS, providerOf } from '../../../shared/providers';
import { readChannel, shortCount } from '../../../shared/twitch';
import { Explore, rows, type Shelf } from './explore';
import { type Choice, exploreChoices, type Filter, libraryChoices, shows } from './filters';
import { frostedArt } from './look';
import { localId, LocalTitles } from './local';
import { call, SERVICE } from './luna';
import { type Place, type Range, releaseText, type ShelfItem, Titles } from './titles';
import { avatar } from './profiles';
import { button, type Child, type Direction, el, icon, timeLeft } from './ui';

/** What a page of the library can hold. */
type Group = Title['kind'] | 'any' | 'recent';

type Page =
  | { name: 'home'; focus?: string }
  | { name: 'all'; kind: Group; filter: Filter; focus?: string; shown: number }
  | { name: 'explore'; focus?: string }
  | { name: 'list'; heading: string; query: ExploreQuery; focus?: string }
  | { name: 'search'; text: string; focus?: string }
  | { name: 'addons'; focus?: string }
  | { name: 'settings'; focus?: string }
  | { name: 'twitch'; text: string; focus?: string }
  | { name: 'twitchsettings'; text: string; focus?: string }
  | { name: 'title'; id: string; season?: number; focus?: string; length?: SpecialLength };

/** How long the show's Specials have to be. A Special without a length counts as any length. */
type SpecialLength = 'any' | 'short' | 'medium' | 'long';

const SPECIAL_LENGTHS: { value: SpecialLength; name: string }[] = [
  { value: 'any', name: 'Any length' },
  { value: 'short', name: 'Under 30 min' },
  { value: 'medium', name: '30 to 60 min' },
  { value: 'long', name: 'Over 60 min' },
];

export interface PlayRequest extends FileRef {
  folder: string;
  position?: number;
  srt?: FileRef[];
  next: FileRef[];
  source?: StreamSource;
  audio?: number;
  subtitle?: string;
}

/** What the TV app asks the service to add to TorBox and start. */
export interface StreamRequest {
  stream: StreamOffer;
  id: string;
  title: string;
  name: string;
  season?: number;
  episode?: number;
  audio?: number;
  subtitle?: string;
}

/** What to carry to a stream that is chosen, such as the tracks of the episode playing now. */
export interface StreamOptions {
  audio?: number;
  subtitle?: string;
  /** The addon whose stream is playing now: its stream for the next episode is chosen straight away. */
  prefer?: string;
}

/** What the addons offer for one title or episode. Each addon's answer is added when it comes. */
interface StreamList extends StreamOptions {
  title: Title;
  place?: Place;
  answers: { address: string; name: string; isDone: boolean; offers: StreamOffer[]; problems: string[] }[];
  /** What the list shows now, in this order. */
  shown: StreamOffer[];
  /** The button that had the focus before the options of a filter opened. */
  focus?: string;
  /** The remote has been used, so the focus stays where it was put. */
  isTouched: boolean;
}

const PICTURES = 'https://image.tmdb.org/t/p';
const ROW = 24;
const ACROSS = 7;
const AT_ONCE = ACROSS * 12;
/** Typing pauses for this long before a search. */
const TYPING = 600;
const SOURCES: Record<LibrarySource, string> = { local: 'Local library', torbox: 'TorBox library' };
/** The icon of the profile is above everything, but the focus starts below it. */
const FIRST_CHOICE = 'button:not(.whose), input';
/** Twitch apps for LG TVs, with Twitch's own first. */
const TWITCH_APPS = [
  { id: 'tv.twitch.tv.starshot.lg', title: 'Twitch' },
  { id: 'com.twitchlite.app', title: 'Twitch Lite' },
  { id: 'twitch.adamffdev.v1', title: 'Twitch AdFree' },
];
/** After this long, the live channels are asked for again. */
const LIVE_AGE = 60 * 1000;
const NAMES: Record<Group, string> = { any: 'All titles', recent: 'Recently added', show: 'TV shows', movie: 'Movies', folder: 'Other videos' };

/** The library's screens: rows of posters, everything of one kind, and the page of a title. */
export class LibraryScreens {
  readonly titles = new Titles();
  private readonly local = new LocalTitles(this.titles);
  private readonly explore = new Explore();
  private hasMovieKey = false;
  /** Adds more titles to the page, when it has any. */
  private more?: () => void;
  cards: Card[] = [];
  /** Trakt's Up Next, once an iPad or iPhone has read it. */
  upNext?: NextCard[];
  tvName = '';
  /** YouTube is switched on in the settings of an iPad or iPhone. */
  showsYouTube = false;
  /** Twitch, as this profile chose it on this TV. */
  twitch?: TwitchCard;
  /** The followed channels that are live, and when they were asked for. */
  private live: { at: number; list?: LiveChannel[]; problem?: string } = { at: 0 };
  /** Twitch apps that the TV says it has. */
  private twitchApps: { id: string; title: string }[] = [];
  addons: StremioAddon[] = [];
  /** What the addons page says about an addon that just answered or failed. */
  addonNote = '';
  /** One line above the library, such as that there is no device to ask for a refresh. */
  note = '';
  /** Behind the page of a title: its own picture, frosted. */
  private art?: HTMLElement;
  /** What is being typed into the addon address field. */
  private addonAddress = '';
  private version = '';
  /** Another profile is on the screen, with screens of its own. Answers that still arrive here are dropped. */
  private isClosed = false;
  /** Whose library this is, for the icon at the top. */
  profile?: ProfileCard;
  private pages: Page[] = [{ name: 'home' }];
  private about = new Map<string, About>();
  /** The lists of episodes that are on their way. */
  private asked = new Map<string, Promise<boolean>>();
  /** A list over the page: what can be done with a title, or its files. */
  private choosing?: { heading: string; items: () => HTMLElement[] };
  /** The streams the addons offer for one title or episode, over its page. */
  private streams?: StreamList;
  /** What that list shows. The service keeps it, so that it is the same for the next title. */
  private streamFilter: StreamFilter = {};

  constructor(
    private stage: HTMLElement,
    private play: (request: PlayRequest) => void,
    private changed: () => void,
    private playStream: (request: StreamRequest) => void = () => {},
    private refreshNow?: () => void,
    private openProfiles: () => void = () => {},
  ) {
    this.titles.needsList = (title) => this.askList(title);
  }

  close(): void {
    this.isClosed = true;
    this.streams = undefined;
    this.choosing = undefined;
  }

  get isEmpty(): boolean {
    return !this.titles.list.length && !this.local.list.length;
  }

  /** Fetches what is new since the last time. */
  async refresh(version: string, local: number): Promise<void> {
    const { watched } = await call(`${SERVICE}/watched`);
    if (watched) this.titles.watched = watched;
    const addons = await call(`${SERVICE}/addons`);
    if (addons.returnValue) Object.assign(this, { addons: addons.addons ?? [], streamFilter: addons.filter ?? {} });
    await this.local.refresh(local);
    if (version !== this.version || !version) {
      const list: Title[] = [];
      let arrived = version;
      for (;;) {
        const reply = await call(`${SERVICE}/library`, { from: list.length });
        if (!reply.returnValue) return;
        // Another library arrived meanwhile, and its own message will follow.
        if (version && reply.version !== version) return;
        arrived = reply.version;
        list.push(...reply.titles);
        this.hasMovieKey = reply.hasMovieKey;
        this.titles.canAsk = this.hasMovieKey;
        if (!reply.titles.length || list.length >= reply.total) break;
      }
      this.version = arrived;
      this.titles.set(list);
      this.local.arrange();
      this.about.clear();
      this.titles.lists.clear();
    }
    this.changed();
  }

  /** Fetches the library, the watched positions and the addons again, and redraws. */
  async reload(): Promise<void> {
    await this.refresh(this.version, this.local.version);
  }

  // Moving between pages

  private get page(): Page {
    return this.pages[this.pages.length - 1];
  }

  private remember(): void {
    this.page.focus = (document.activeElement as HTMLElement | null)?.dataset.id ?? this.page.focus;
  }

  private open(page: Page): void {
    this.remember();
    this.pages.push(page);
    this.draw();
  }

  /** Returns false when there is nothing to go back to. */
  back(): boolean {
    // The options of a filter lie over the streams.
    if (this.choosing) {
      this.choosing = undefined;
      this.draw();
      return true;
    }
    if (this.streams) {
      this.streams = undefined;
      this.draw();
      return true;
    }
    if (this.pages.length === 1) return false;
    this.pages.pop();
    this.draw();
    return true;
  }

  /** Called before another screen takes over, so that the focus is still in place later. */
  leave(): void {
    if (!this.choosing && !this.streams) this.remember();
    this.choosing = undefined;
    this.streams = undefined;
  }

  /** Whether the addons' streams are over the page. */
  get showingStreams(): boolean {
    return !!this.streams;
  }

  // Drawing

  draw(): void {
    if (this.isClosed) return;
    const { page } = this;
    // Drawing the search again would close the TV's keyboard.
    if (['search', 'twitch', 'twitchsettings'].includes(page.name) && document.activeElement?.classList.contains('search')) return;
    this.more = undefined;
    this.art = undefined;
    if (this.stage.querySelector('.library') && !this.choosing && !this.streams) this.keepFocus();
    let content: HTMLElement;
    if (page.name === 'title') {
      const title = this.titles.get(page.id) ?? this.explore.seen.get(page.id) ?? this.local.get(page.id);
      if (!title) {
        this.pages = [{ name: 'home' }];
        return this.draw();
      }
      content = this.drawTitle(title, page);
    } else if (page.name === 'addons') content = this.drawAddons();
    else if (page.name === 'settings') content = this.drawSettings();
    else if (page.name === 'twitch') content = this.drawTwitch(page);
    else if (page.name === 'twitchsettings') content = this.drawTwitchSettings(page);
    else if (page.name === 'explore') content = this.drawExplore();
    else if (page.name === 'list') content = this.drawList(page);
    else if (page.name === 'search') content = this.drawSearch(page);
    else content = page.name === 'all' ? this.drawAll(page) : this.drawHome();
    content.classList.add('library');
    // The page of a title lies over a frosted copy of it.
    content.classList.toggle('titled', !!this.art);
    const place = this.streams && this.streamFocus(this.streams);
    this.stage.replaceChildren(
      ...(this.art ? [this.art] : []),
      content,
      ...(this.streams ? [this.drawStreams(this.streams)] : []),
      ...(this.choosing ? [this.drawChoice(this.choosing)] : []),
    );
    if (place && !this.choosing) return place();
    const overlay = this.choosing ? '.choice:last-child' : null;
    if (overlay) this.focus(this.stage.querySelector<HTMLElement>(`${overlay} [data-first]`) ?? this.stage.querySelector<HTMLElement>(`${overlay} button`));
    else this.focus(this.find(page.focus) ?? this.stage.querySelector<HTMLElement>('[data-first]') ?? this.stage.querySelector<HTMLElement>(FIRST_CHOICE));
  }

  // Stremio addons

  /** Asks the addons for a title's or an episode's streams and shows them over its page. */
  findStreams(title: Title, place?: Place, season?: number, options: StreamOptions = {}): void {
    let wanted: Place | undefined = place;
    if (title.kind === 'show' && !wanted) {
      // A show needs an episode. The page is showing one season; its first episode is the usual choice.
      const chosen = season ?? this.titles.current(title)?.season ?? this.about.get(`${title.id}/`)?.seasons[0] ?? 1;
      const first = this.about.get(`${title.id}/${chosen}`)?.episodes[0]?.number ?? this.titles.episodes(title, chosen)[0] ?? this.about.get(`${title.id}/`)?.episodes[0]?.number ?? 1;
      wanted = { season: chosen, episode: first };
    }
    const state: StreamList = {
      title,
      place: wanted,
      answers: this.addons.map(({ address, name }) => ({ address, name: name || 'Stremio addon', isDone: false, offers: [], problems: [] })),
      shown: [],
      isTouched: false,
      ...options,
    };
    // Two of the same addon, each with a service of its own, are told apart.
    state.answers.forEach((answer, index) => {
      const before = state.answers.slice(0, index).filter(({ address }) => this.addons.find((addon) => addon.address === address)?.name === answer.name).length;
      if (before) answer.name += ` ${before + 1}`;
    });
    this.choosing = undefined;
    this.streams = state;
    this.draw();
    for (const answer of state.answers) {
      void call(`${SERVICE}/streams`, { id: title.id, season: wanted?.season, episode: wanted?.episode, addon: answer.address }).then((reply) => {
        if (this.streams !== state) return;
        answer.isDone = true;
        answer.offers = reply.returnValue ? (reply.streams ?? []).slice().sort(bestFirst) : [];
        answer.problems = reply.returnValue ? reply.problems ?? [] : [`${answer.name}: The addon could not be asked.`];
        // For the next episode of a video that came from an addon, its own stream is taken straight away when it has one.
        const { service, addon } = this.chosenStreams(state);
        const mayPick = !state.isTouched && !this.choosing && (!addon || addon === answer.address);
        const same = state.prefer && mayPick ? answer.offers.find((offer) => offer.addon === state.prefer && !offer.waits && (!service || offer.service === service)) : undefined;
        if (same) return this.pickStream(same);
        this.draw();
      });
    }
  }

  /** The filter as it can be used for this title: an addon that has been removed since no longer counts. */
  private chosenStreams({ answers }: StreamList): StreamFilter {
    const { service, addon } = this.streamFilter;
    return { service, addon: answers.some(({ address }) => address === addon) ? addon : undefined };
  }

  private setStreamFilter(filter: StreamFilter): void {
    this.streamFilter = filter;
    void call(`${SERVICE}/filterStreams`, filter);
  }

  /** Remembers where the focus is, and puts it back on the same stream at the same height once more streams have come in. */
  private streamFocus(state: StreamList): () => void {
    const list = this.stage.querySelector<HTMLElement>('.streams .files');
    const active = document.activeElement as HTMLElement | null;
    const id = list?.contains(active) ? active!.dataset.id : undefined;
    const offer = id?.startsWith('stream:') ? state.shown[Number(id.slice(7))] : undefined;
    const height = id ? active!.getBoundingClientRect().top : 0;
    if (id) state.focus = id;
    return () => {
      const at = offer ? state.shown.indexOf(offer) : -1;
      const wanted = !state.isTouched ? undefined : at >= 0 ? `stream:${at}` : state.focus;
      const next = this.stage.querySelector<HTMLElement>('.streams .files')!;
      // Clear goes away once it has been pressed.
      const node = wanted ? next.querySelector<HTMLElement>(`[data-id="${wanted}"]`) ?? (wanted === 'filter:clear' ? next.querySelector<HTMLElement>('[data-id="filter:service"]') : null) : null;
      if (node && id) {
        node.focus({ preventScroll: true });
        next.scrollTop += node.getBoundingClientRect().top - height;
      } else this.focus(node ?? next.querySelector<HTMLElement>('[data-first]') ?? next.querySelector<HTMLElement>('button'));
    };
  }

  private drawStreams(state: StreamList): HTMLElement {
    const size = (bytes?: number) => {
      if (!bytes) return '';
      const units = ['B', 'KB', 'MB', 'GB', 'TB'];
      let value = bytes;
      let unit = 0;
      while (value >= 1000 && unit < units.length - 1) {
        value /= 1000;
        unit += 1;
      }
      return `${value >= 100 || unit === 0 ? Math.round(value) : value >= 10 ? value.toFixed(0) : value.toFixed(1)} ${units[unit]}`;
    };
    const heading = `${state.title.name}${state.place ? `, S${state.place.season} E${state.place.episode}` : ''}`;
    const chosen = this.chosenStreams(state);
    const asked = state.answers.filter(({ address }) => !chosen.addon || address === chosen.addon);
    const waiting = asked.filter(({ isDone }) => !isDone);
    const problems = asked.flatMap((answer) => answer.problems);
    const all = asked.flatMap(({ name, offers }) => offers.map((offer) => ({ name, offer }))).filter(({ offer }) => !chosen.service || offer.service === chosen.service);
    all.sort((a, b) => bestFirst(a.offer, b.offer));
    state.shown = all.map(({ offer }) => offer);
    const services = (['torbox', 'realdebrid'] as const).filter((service) => service === chosen.service || state.answers.some(({ offers }) => offers.some((offer) => offer.service === service)));
    // The page under the list keeps its own place.
    const { focus } = this.page;
    const filters = this.filters<StreamFilter>(
      [
        { id: 'service', name: 'Debrid service', all: 'All debrid services', options: services.map((value) => ({ value, name: SERVICES[value] })) },
        { id: 'addon', name: 'Addon', all: 'All addons', options: state.answers.map(({ address, name }) => ({ value: address, name })) },
      ],
      chosen,
      (filter) => {
        state.isTouched = true;
        this.page.focus = focus;
        this.setStreamFilter(filter);
      },
    );
    const rows = all.map(({ name, offer }, index) => {
      const rest = [size(offer.size), offer.quality, offer.service && SERVICES[offer.service], name].filter(Boolean).join('  ·  ');
      const node = this.focusable(
        `stream:${index}`,
        button(
          'stream',
          () => this.pickStream(offer),
          el('span', 'detail', offer.title),
          el(
            'span',
            'quiet facts',
            offer.seeders !== undefined && el('span', 'peers', `👤 ${offer.seeders}`),
            offer.languages?.length ? el('span', 'languages', languageLine(offer.languages)) : undefined,
            offer.subtitles && icon('subtitles'),
            rest && el('span', 'rest', offer.waits ? `${rest}  ·  Not ready yet` : rest),
          ),
        ),
      );
      return this.line([index === 0 ? first(node) : node]);
    });
    const names = waiting.map(({ name }) => name);
    const wait = names.length ? `Waiting for ${names.length > 2 ? `${names.length} addons` : names.join(' and ')}…` : '';
    const isFiltered = !!(chosen.service || chosen.addon);
    const nothing = rows.length || names.length || problems.length ? '' : isFiltered ? 'Nothing matches these filters.' : 'The addons have nothing for this title.';
    const back = this.focusable('streams:back', button('pill', () => this.back(), 'Back'));
    return el(
      'div',
      'choice streams',
      el(
        'div',
        'files',
        el('h2', '', heading),
        filters,
        ...[wait, ...problems, nothing].filter(Boolean).map((text) => el('p', 'quiet', text)),
        ...rows,
        this.line([rows.length ? back : first(back)]),
      ),
    );
  }

  private pickStream(offer: StreamOffer): void {
    const state = this.streams;
    if (!state) return;
    this.streams = undefined;
    this.draw();
    const title = state.place ? `${state.title.name}, S${state.place.season} E${state.place.episode}` : state.title.name;
    this.playStream({ stream: offer, id: state.title.id, title, name: state.title.name, season: state.place?.season, episode: state.place?.episode, audio: state.audio, subtitle: state.subtitle });
  }

  /** Whether the addons can be asked for this title: they are set up, and it is a movie or show The Movie Database knows. */
  canAddon(title: Title): boolean {
    return this.addons.length > 0 && /^(?:movie|show):\d+(?:@\d+)?$/.test(title.id) && title.kind !== 'folder';
  }

  /** The title a playing video belongs to: the one in the library, or one made from the addon it came from. */
  titleFor(file: string, source?: StreamSource): Title | undefined {
    const known = this.titles.of(file)?.title;
    if (known) return known;
    if (source && /^(?:movie|show):\d+(?:@\d+)?$/.test(source.id)) {
      return { id: source.id, kind: source.kind, name: source.name, added: 0, files: [] };
    }
    return undefined;
  }

  /**
   * The next episode of a show in the library, for a place The Movie Database lists. The version in the same folder as the
   * current one comes first. Other cards of the same show, with another year, are looked at too.
   */
  nextEpisode(title: Title, place: Place, current: string): { title: Title; file: TitleFile } | undefined {
    const number = /^show:(\d+)(?:@\d+)?$/.exec(title.id)?.[1];
    if (!number) return undefined;
    const same = (other: Title) => other.kind === 'show' && new RegExp(`^show:${number}(?:@\\d+)?$`).test(other.id);
    const shows = [title, ...this.titles.list.filter((other) => other !== title)].filter(same);
    const now = this.titles.of(current)?.file;
    for (const show of shows) {
      const versions = this.titles.versions(show, place);
      if (!versions.length) continue;
      const file = (now && versions.find(({ folder }) => folder === now.folder)) ?? this.titles.version(show, place);
      if (file) return { title: show, file };
    }
    return undefined;
  }

  /** The addons page: the ones kept, and what they say. */
  private openAddons(): void {
    this.open({ name: 'addons' });
  }

  private drawAddons(): HTMLElement {
    const rows: HTMLElement[] = [];
    for (const addon of this.addons) {
      const host = addon.address.replace(/^https?:\/\//, '').replace(/\/.*$/, '');
      const remove = this.focusable(`addon:remove:${addon.address}`, button('pill', () => this.confirm(`Remove ${addon.name || 'this addon'}?`, 'It is also removed from the iPhones and iPads linked to this TV.', 'Remove', () => void this.removeAddon(addon.address)), 'Remove'));
      const test = this.focusable(`addon:test:${addon.address}`, button('pill', () => void this.testAddon(addon.address), 'Test'));
      rows.push(
        this.line([
          el('span', 'addon-name', el('span', 'detail', addon.name || 'Stremio addon'), el('span', 'quiet', host)),
          test,
          remove,
        ]),
      );
    }
    // A field to add an addon here too, as on the iPad or iPhone. The button is on its own line,
    // so that Down from the field reaches it.
    const field = this.focusable('addon:address', el('input', 'search'));
    Object.assign(field, { type: 'text', value: this.addonAddress, placeholder: 'Addon address' });
    field.addEventListener('input', () => (this.addonAddress = field.value));
    const add = this.focusable('addon:add', button('pill', () => void this.addAddon(field.value), 'Add addon'));
    first(field);
    return this.screen(
      el('header', '', el('h1', 'small', 'Stremio addons'), el('span', 'quiet', 'Shared with your iPad or iPhone')),
      el('p', 'nothing quiet', this.addons.length ? 'Addons are read-only. Only the names of titles are sent to them.' : 'No addons added yet. Add one here or in AirTV on your iPad or iPhone.'),
      this.addonNote && el('p', 'nothing quiet', this.addonNote),
      this.line([field]),
      this.line([add]),
      ...rows,
      this.line([first(this.focusable('addon:back', button('pill', () => this.back(), 'Back')))]),
    );
  }

  private async addAddon(text: string): Promise<void> {
    const address = text.trim();
    if (!address) return;
    this.addonNote = 'Checking the addon…';
    this.draw();
    const reply = await call(`${SERVICE}/addAddon`, { address });
    if (reply.returnValue) {
      this.addonNote = `${reply.name} was added.`;
      this.addonAddress = '';
    } else {
      this.addonNote = reply.errorCode === 'badUrl' ? 'That is not an addon address.' : 'The addon did not answer with its name.';
    }
    await this.refreshAddons();
    this.draw();
  }

  private async removeAddon(address: string): Promise<void> {
    await call(`${SERVICE}/removeAddon`, { address });
    await this.refreshAddons();
    this.draw();
  }

  private async testAddon(address: string): Promise<void> {
    this.addonNote = 'Testing…';
    this.draw();
    const reply = await call(`${SERVICE}/testAddon`, { address });
    this.addonNote = reply.returnValue ? `${reply.name} is answering.` : `The addon did not answer (${reply.errorCode ?? 'unknown'}).`;
    await this.refreshAddons();
    this.draw();
  }

  /** Fetches the addons only, without the library. */
  private async refreshAddons(): Promise<void> {
    const reply = await call(`${SERVICE}/addons`);
    if (reply.returnValue) this.addons = reply.addons ?? [];
  }

  /** The addons as the service gave them, the ones added on this or another device. */
  setAddons(addons: StremioAddon[]): void {
    const changed = addons.length !== this.addons.length || addons.some((addon, index) => addon.address !== this.addons[index]?.address || addon.name !== this.addons[index]?.name);
    this.addons = addons;
    if (changed && this.page.name === 'addons') this.draw();
  }

  /** Only when the page is still the one on the screen. */
  private keepFocus(): void {
    const id = (document.activeElement as HTMLElement | null)?.dataset.id;
    if (id && this.stage.querySelector<HTMLElement>('.library')?.dataset.page === this.pageName) this.page.focus = id;
  }

  private get pageName(): string {
    const { page } = this;
    return page.name === 'title' ? page.id : page.name === 'all' ? page.kind : page.name;
  }

  private find(id?: string): HTMLElement | null {
    return id ? this.stage.querySelector<HTMLElement>(`[data-id="${CSS.escape(id)}"]`) : null;
  }

  /** YouTube plays in its own app, on this TV and on the Apple TV. */
  private async openYouTube(): Promise<void> {
    const reply = await call('luna://com.webos.applicationManager/launch', { id: 'youtube.leanback.v4' });
    if (reply?.returnValue) return;
    this.note = 'YouTube did not open. Check that its app is installed on this TV.';
    this.draw();
  }

  // Settings, Twitch and More

  /** Asks before something that cannot be taken back with one press. */
  private confirm(heading: string, detail: string, name: string, act: () => void): void {
    this.show(heading, () => [
      el('p', 'quiet', detail),
      this.item(name, () => {
        this.choosing = undefined;
        act();
        this.draw();
      }),
      first(this.item('Cancel', () => this.back())),
    ]);
  }

  /** What belongs to the profile on the screen, and can be changed on the TV itself. */
  private drawSettings(): HTMLElement {
    const { profile, addons } = this;
    const devices = profile?.devices ?? [];
    const setting = this.setting.bind(this);
    const unlink = ({ id, name }: { id: string; name: string }) => {
      const isLast = devices.length === 1;
      const detail = isLast
        ? `No other device is linked to ${profile!.name}. Its library, addons and sign-ins are removed from this TV. Nothing changes on ${name}, in TorBox or on Trakt.`
        : `Nothing changes on ${name}. To use it with this TV again, forget the TV there, then add it again.`;
      this.confirm(`Unlink ${name}?`, detail, 'Unlink', () => {
        // Without a library, the TV starts from its first page again.
        if (isLast) this.pages = [{ name: 'home' }];
        void call(`${SERVICE}/unlinkDevice`, { id });
      });
    };
    return this.screen(
      this.header(el('h1', 'small', 'Settings'), el('span', 'quiet', this.tvName)),
      setting('profiles', 'Profiles', profile ? `${profile.name} is watching` : '', 'Open', () => this.openProfiles()),
      setting('source', 'Library', `Shows the ${SOURCES[this.local.source]}`, 'Change', () => this.chooseLibrary()),
      setting('addons', 'Stremio addons', addons.length ? `${addons.length} added, shared with your iPhones and iPads` : 'None added', 'Open', () => this.openAddons()),
      this.twitch?.isOn && setting('twitchsettings', 'Twitch', this.twitch.opens === 'app' ? 'Its button opens the Twitch app' : 'Its button shows live channels in AirTV', 'Open', () => this.openTwitchSettings()),
      el('section', '', el('h2', '', 'Linked iPhones and iPads'),
        ...devices.map((device) => setting(`device:${device.id}`, device.name, profile!.name, 'Unlink', () => unlink(device))),
        !devices.length && el('p', 'nothing quiet', 'None. Open AirTV on your iPhone or iPad, go to Settings, TV, and add this TV.')),
    );
  }

  /** A setting with what it is now, and the button that changes it. */
  private setting(id: string, name: string, detail: string, label: string, press?: () => void): HTMLElement {
    return this.line([el('span', 'addon-name', el('span', 'detail', name), el('span', 'quiet', detail)), !!press && this.focusable(id, button('pill', press, label))]);
  }

  /** The app that was chosen, or the live channels. */
  private openTwitch(): void {
    if (this.twitch?.opens !== 'app') {
      return this.open({ name: 'twitch', text: '' });
    }
    void call('luna://com.webos.applicationManager/launch', { id: this.twitch.app || TWITCH_APPS[0].id }).then((reply) => {
      this.note = reply?.returnValue ? '' : 'The Twitch app did not open. Check in Settings, Twitch, that the right app is chosen and that it is installed.';
      if (this.note) this.draw();
    });
  }

  /** Asks which followed channels are live. */
  private askLive(): void {
    if (!this.twitch?.account) return;
    const asked = (this.live = { ...this.live, at: Date.now(), problem: undefined });
    void call(`${SERVICE}/twitchLive`).then((reply) => {
      if (this.live !== asked) return;
      this.live = { at: Date.now(), list: reply.returnValue ? reply.live : undefined, problem: reply.returnValue ? undefined : 'Twitch did not answer. Go back and open this page again.' };
      if (this.page.name === 'twitch') this.changed();
    });
  }

  /** Live channels play in AirTV itself. Twitch's own pages are only on the iPad and iPhone. */
  private drawTwitch(page: Extract<Page, { name: 'twitch' }>): HTMLElement {
    const { account, channels = [] } = this.twitch ?? {};
    // Another account has signed in, or the page comes back after a stream.
    if (account && Date.now() - this.live.at > LIVE_AGE) this.askLive();
    const problem = el('p', 'nothing quiet');
    const watch = (text: string) => {
      const channel = readChannel(text);
      problem.textContent = channel ? '' : 'That is not the name of a channel.';
      if (channel) this.play({ file: `twitch:${channel}`, title: channel, folder: 'Twitch', next: [] });
    };
    const field = this.focusable('channel', el('input', 'search'));
    Object.assign(field, { type: 'text', value: page.text, placeholder: 'Name of a channel' });
    field.addEventListener('input', () => (page.text = field.value));
    const lines = (nodes: HTMLElement[]) => {
      const all: HTMLElement[] = [];
      for (let at = 0; at < nodes.length; at += 4) all.push(this.line(nodes.slice(at, at + 4)));
      return all;
    };
    const live = (account && this.live.list) || [];
    const cards = live.map((one) => {
      const image = el('img');
      image.alt = '';
      image.addEventListener('error', () => image.remove());
      image.src = one.picture;
      return this.focusable(`live:${one.channel}`, button('still', () => watch(one.channel),
        el('span', 'picture', el('span', 'tile', one.name), one.picture && image),
        el('span', 'name', one.name),
        el('span', 'left', [one.game, `${shortCount(one.viewers)} watching`].filter(Boolean).join('  ·  ')),
        el('span', 'left clipped', one.title)));
    });
    const recent = channels.map((channel) => this.focusable(`channel:${channel}`, button('pill', () => watch(channel), channel)));
    const settings = !account && this.focusable('twitchsettings', button('pill', () => this.openTwitchSettings(), 'Twitch settings'));
    const go = this.focusable('watch', button('pill', () => watch(field.value), 'Watch live'));
    // Not the field, because that opens the keyboard.
    first((cards[0] ?? recent[0] ?? (settings || go)) as HTMLElement);
    const said = !account ? 'Sign in to see which channels you follow are live.' : this.live.problem ?? (!this.live.list ? 'Loading' : live.length ? '' : 'None of the channels you follow is live.');
    return this.screen(
      this.header(el('h1', 'small', 'Twitch')),
      el('section', '', el('h2', '', 'Live channels you follow'), said && el('p', 'nothing quiet', said), settings && this.line([settings]), ...lines(cards)),
      recent.length > 0 && el('section', '', el('h2', '', 'Watched on this TV'), ...lines(recent)),
      el('section', '', el('h2', '', 'Another channel'), this.line([field]), this.line([go]), problem),
    );
  }

  private openTwitchSettings(): void {
    this.open({ name: 'twitchsettings', text: '' });
    // LG keeps this for its own apps on some TVs. Without an answer, the known apps and the field are there.
    void call('luna://com.webos.applicationManager/listLaunchPoints').then((reply) => {
      const all: any[] = Array.isArray(reply?.launchPoints) ? reply.launchPoints : [];
      this.twitchApps = all.filter(({ id, title }) => typeof id === 'string' && /twitch/i.test(`${id} ${title}`)).map(({ id, title }) => ({ id, title: String(title || id) }));
    });
  }

  private drawTwitchSettings(page: Extract<Page, { name: 'twitchsettings' }>): HTMLElement {
    const { opens, app, account, canSignIn } = this.twitch ?? { opens: 'live', app: '', canSignIn: false };
    const choose = (choice: { opens?: string; app?: string }) => {
      this.choosing = undefined;
      // The service answers with a new snapshot, which draws the page again.
      void call(`${SERVICE}/chooseTwitch`, choice).then(() => this.draw());
      this.draw();
    };
    const mark = (isCurrent: boolean, name: string, act: () => void) => {
      const item = this.item(`${isCurrent ? '✓ ' : ''}${name}`, act);
      return isCurrent ? first(item) : item;
    };
    const current = app || TWITCH_APPS[0].id;
    const apps = [...this.twitchApps, ...TWITCH_APPS.filter(({ id }) => !this.twitchApps.some((other) => other.id === id))];
    const known = apps.find(({ id }) => id === current);
    const field = this.focusable('appid', el('input', 'search'));
    Object.assign(field, { type: 'text', value: page.text, placeholder: 'App id of another Twitch app' });
    field.addEventListener('input', () => (page.text = field.value));
    const problem = el('p', 'nothing quiet');
    const take = () => {
      const id = field.value.trim();
      if (!/^[\w-]+(?:\.[\w-]+)+$/.test(id)) return void (problem.textContent = 'That is not an app id. It looks like com.example.app.');
      page.text = '';
      choose({ app: id, opens: 'app' });
    };
    return this.screen(
      this.header(el('h1', 'small', 'Twitch')),
      this.setting('twitchopens', 'The Twitch button', opens === 'app' ? 'Opens the Twitch app' : 'Shows live channels in AirTV', 'Change', () =>
        this.show('The Twitch button', () => [
          mark(opens !== 'app', 'Show live channels in AirTV', () => choose({ opens: 'live' })),
          mark(opens === 'app', 'Open the Twitch app', () => choose({ opens: 'app' })),
        ])),
      this.setting('twitchaccount', 'Account', account ? `Signed in as ${account}` : canSignIn ? 'Sign in to see the live channels you follow' : 'First add your Twitch Client ID in AirTV on your iPhone or iPad, in Settings, YouTube and Twitch',
        account ? 'Sign out' : 'Sign in', account ? () => void call(`${SERVICE}/twitchSignOut`) : canSignIn ? () => void this.signInToTwitch() : undefined),
      this.setting('twitchapp', 'Twitch app', known ? known.title : current, 'Change', () =>
        this.show('Twitch app', () => apps.map(({ id, title }) => mark(id === current, title, () => choose({ app: id, opens: 'app' }))))),
      this.line([field]),
      this.line([this.focusable('useapp', button('pill', take, 'Use this app id'))]),
      problem,
    );
  }

  /** Shows the code to enter on a phone, until that is done. */
  private async signInToTwitch(): Promise<void> {
    let text = 'Asking Twitch for a code…';
    let code = '';
    const items = () => [code ? el('p', 'signin', code) : '', el('p', 'quiet', text), first(this.item('Cancel', () => this.back()))].filter(Boolean) as HTMLElement[];
    this.show('Sign in to Twitch', items);
    const { choosing } = this;
    const isOpen = () => !this.isClosed && this.choosing === choosing;
    const asked = await call(`${SERVICE}/twitchSignIn`);
    if (!isOpen()) return;
    if (asked.returnValue) [code, text] = [asked.code, `On your phone, open ${asked.address} and enter this code.`];
    else text = asked.errorCode === 'CLIENT' ? 'Twitch does not know this Client ID. Check it in AirTV on your iPhone or iPad.' : 'Twitch did not answer. Try again.';
    this.draw();
    while (asked.returnValue && isOpen()) {
      await new Promise((resolve) => setTimeout(resolve, asked.wait * 1000));
      if (!isOpen()) return;
      const reply = await call(`${SERVICE}/twitchCheck`);
      if (!isOpen()) return;
      if (reply.returnValue ? !reply.isDone : reply.errorCode === 'NO_ANSWER') continue;
      if (reply.returnValue) {
        this.choosing = undefined;
        this.live = { at: 0 };
      } else [code, text] = ['', 'The code has run out. Go back and sign in again.'];
      return this.draw();
    }
  }

  /** What has no button of its own on the first page. */
  private showMoreMenu(): void {
    this.show('More', () =>
      (['any', 'recent', 'show', 'movie', 'folder'] as const).filter((kind) => kind === 'any' || this.group(kind).length).map((kind) =>
        this.item(NAMES[kind], () => {
          this.choosing = undefined;
          this.openAll(kind);
        }),
      ),
    );
  }

  /** The titles of the library that was chosen. Everything that belongs to files, such as Continue Watching, uses all of TorBox instead. */
  private get shown(): Title[] {
    return this.local.source === 'local' ? this.local.list : this.titles.list;
  }

  /** Chooses which library this TV shows. The iPad and iPhone have this in Settings. */
  private chooseLibrary(): void {
    this.show('Show', () =>
      (['local', 'torbox'] as const).map((source) => {
        const isCurrent = source === this.local.source;
        const item = this.item(`${isCurrent ? '✓ ' : ''}${SOURCES[source]}`, () => {
          this.choosing = undefined;
          this.local.source = source;
          this.draw();
          void call(`${SERVICE}/showLibrary`, { source });
        });
        return isCurrent ? first(item) : item;
      }),
    );
  }

  private drawHome(): HTMLElement {
    const list = this.shown;
    const recent = [...list].sort((a, b) => b.added - a.added).slice(0, ROW);
    const continuing = this.titles.shelf(this.cards, this.upNext);
    return this.screen(
      this.header(el('span', 'brand', 'AirTV'), el('span', 'quiet', this.tvName)),
      this.options([
        this.hasMovieKey && this.focusable('search', button('pill', () => this.open({ name: 'search', text: '' }), 'Search')),
        this.hasMovieKey && this.focusable('explore', button('pill', () => this.open({ name: 'explore' }), 'Explore')),
        this.showsYouTube && this.focusable('youtube', button('pill', () => void this.openYouTube(), 'YouTube')),
        this.twitch?.isOn && this.focusable('twitch', button('pill', () => this.openTwitch(), 'Twitch')),
        this.focusable('settings', button('pill', () => this.open({ name: 'settings' }), 'Settings')),
        this.focusable('more', button('pill', () => this.showMoreMenu(), 'More')),
      ]),
      this.noteLine(),
      continuing.length > 0 && this.row('Continue Watching', continuing.map((item) => ('card' in item ? this.continueCard(item.card) : this.nextCard(item)))),
      !list.length && el('p', 'nothing quiet', this.local.source === 'local'
        ? 'Your local library is empty. Hold OK on a movie or show, then choose Add to Library.'
        : 'There are no videos in TorBox.'),
      list.length > 0 && this.row('Recently added', recent.map((title, index) => (index || continuing.length ? this.poster(title, 'recent') : first(this.poster(title, 'recent')))), () => this.openAll('recent')),
      ...(['show', 'movie', 'folder'] as const).map((kind) => {
        const all = list.filter((title) => title.kind === kind);
        if (!all.length) return false;
        const posters = all.slice(0, ROW).map((title) => this.poster(title, kind));
        if (all.length > ROW) {
          posters.push(this.focusable(`all:${kind}`, button('poster', () => this.openAll(kind), el('span', 'picture', el('span', 'tile', `View all ${all.length}`)))));
        }
        return this.row(NAMES[kind], posters, () => this.openAll(kind));
      }),
    );
  }

  private openAll(kind: Group): void {
    this.open({ name: 'all', kind, filter: {}, shown: AT_ONCE });
  }

  /** The titles of a page, without its filters. */
  private group(kind: Group): Title[] {
    const list = this.shown;
    if (kind === 'recent') return [...list].sort((a, b) => b.added - a.added);
    return kind === 'any' ? list : list.filter((title) => title.kind === kind);
  }

  private drawAll(page: Extract<Page, { name: 'all' }>): HTMLElement {
    const group = this.group(page.kind);
    const all = group.filter((title) => shows(title, page.filter, this.titles));
    const rows: HTMLElement[] = [];
    for (let at = 0; at < Math.min(all.length, page.shown); at += ACROSS) {
      rows.push(this.line(all.slice(at, at + ACROSS).map((title) => this.poster(title, page.kind))));
    }
    if (rows.length) first(rows[0].firstElementChild as HTMLElement);
    const filters = this.filters(libraryChoices(group), page.filter, (filter) => Object.assign(page, { filter, shown: AT_ONCE }));
    return this.screen(
      this.header(el('h1', 'small', NAMES[page.kind]), el('span', 'quiet', all.length < group.length ? `${all.length} of ${group.length}` : String(all.length))),
      filters,
      ...(rows.length ? rows : [el('p', 'nothing quiet', group.length ? 'Nothing matches these filters.' : 'There is nothing here yet.')]),
    );
  }

  /** A button for each filter. Pressing one opens its list. */
  private filters<Values extends object>(choices: Choice<Values>[], chosen: Values, change: (values: Values) => void): HTMLElement {
    const choose = (values: Values) => {
      this.choosing = undefined;
      change(values);
      this.draw();
    };
    const isSet = choices.some(({ id }) => chosen[id] !== undefined);
    const nothing = choices.reduce((values, { id }) => ({ ...values, [id]: undefined }), chosen);
    return this.line([
      ...choices.map(({ id, name, all, options }) => {
        const current = options.find(({ value }) => value === chosen[id]);
        const open = () =>
          this.show(name, () =>
            [{ value: undefined, name: all }, ...options].map((option) => {
              const isCurrent = option.value === chosen[id];
              const item = this.item(`${isCurrent ? '✓ ' : ''}${option.name}`, () => choose({ ...chosen, [id]: option.value }));
              return isCurrent ? first(item) : item;
            }),
          );
        return this.focusable(`filter:${id}`, button(current ? 'season chosen' : 'season filter', open, current?.name ?? name));
      }),
      isSet && this.focusable('filter:clear', button('season filter', () => {
        this.page.focus = `filter:${choices[0].id}`;
        choose(nothing);
      }, 'Clear')),
    ]);
  }

  private drawExplore(): HTMLElement {
    const browse = (kind: ExploreQuery['kind'], name: string) =>
      this.focusable(`browse:${kind}`, button('pill', () => this.open({ name: 'list', heading: name, query: { list: 'browse', kind } }), name));
    return this.screen(
      this.header(el('h1', 'small', 'Explore')),
      this.options([
        this.focusable('search', button('pill', () => this.open({ name: 'search', text: '' }), 'Search')),
        this.focusable('library', button('pill', () => this.showLibrary(), 'Library')),
        browse('movie', 'Browse movies'),
        browse('show', 'Browse TV shows'),
        this.focusable('providers', button('pill', () => this.chooseProvider((provider) => {
          this.open({ name: 'list', heading: provider.name, query: { list: 'browse', kind: 'show', provider: provider.id } });
        }), 'Providers')),
      ]),
      this.noteLine(),
      ...rows(this.titles.watchedLast(2)).map(({ name, query }) => {
        const id = `${query.list}-${query.kind}${query.like ?? ''}`;
        const viewAll = () => this.open({ name: 'list', heading: name, query });
        const section = this.row(name, [], viewAll);
        this.fill(section.querySelector<HTMLElement>('.line:not(.heading)')!, this.explore.shelf(query), ROW, (shelf) => [
          ...shelf.titles.slice(0, ROW).map((title) => this.poster(title, id)),
          this.focusable(`all:${id}`, button('poster', viewAll, el('span', 'picture', el('span', 'tile', 'View all')))),
        ]);
        return section;
      }),
    );
  }

  private chooseProvider(choose: (provider: Provider) => void, current?: Provider): void {
    this.show('Providers', () =>
      PROVIDERS.map((provider) => {
        const item = this.item(`${provider === current ? '✓ ' : ''}${provider.name}`, () => {
          this.choosing = undefined;
          choose(provider);
        });
        return provider === current ? first(item) : item;
      }),
    );
  }

  /** The provider a list is about, and whether it shows its TV shows or its movies. */
  private providerLine(page: Extract<Page, { name: 'list' }>, provider: Provider): HTMLElement {
    const { query } = page;
    const change = (next: Provider, kind: ExploreQuery['kind']) => {
      // Movies and shows have different genres.
      page.query = { ...query, provider: next.id, kind, genre: kind === query.kind ? query.genre : undefined };
      page.heading = next.name;
      this.draw();
    };
    const pick = () => this.chooseProvider((next) => change(next, hasMovies(next) ? query.kind : 'show'), provider);
    const show = (kind: ExploreQuery['kind'], name: string) =>
      this.focusable(`kind:${kind}`, button(kind === query.kind ? 'season chosen' : 'season filter', () => change(provider, kind), name));
    return this.line([
      this.focusable('provider', button('season filter', pick, 'Change provider')),
      show('show', 'TV shows'),
      hasMovies(provider) && show('movie', 'Movies'),
      el('span', 'quiet', providerNote(provider, query.kind)),
    ]);
  }

  /** The buttons at the top of the first page and of Explore, with Refresh at the end. */
  private options(children: Child[]): HTMLElement {
    const line = this.line([...children, this.focusable('refresh', button('pill', () => this.refreshNow?.(), 'Refresh'))]);
    line.classList.add('options');
    return line;
  }

  /** Says why a refresh could not be passed on, or YouTube did not open. */
  private noteLine(): HTMLElement | false {
    return !!this.note && el('p', 'nothing quiet', this.note);
  }

  /** Throws away the Explore lists, so that they are fetched again. */
  refreshExplore(): void {
    this.explore.clear();
  }

  private showLibrary(): void {
    this.pages = [{ name: 'home' }];
    this.draw();
  }

  private drawList(page: Extract<Page, { name: 'list' }>): HTMLElement {
    const { query } = page;
    const isBrowsing = query.list === 'browse';
    const bar = el('div', '');
    const drawBar = () => bar.replaceChildren(this.filters(exploreChoices(this.explore.genres[query.kind]), query, (changed) => (page.query = changed)));
    if (isBrowsing) drawBar();
    let hasGenres = this.explore.genres[query.kind].length > 0;
    const grid = this.grid(query, `${query.list}-${query.kind}`, () => {
      // The names of the genres arrive with the first titles.
      if (!isBrowsing || hasGenres || !this.explore.genres[query.kind].length) return;
      hasGenres = true;
      const focus = (document.activeElement as HTMLElement | null)?.dataset.id;
      drawBar();
      if (focus && document.activeElement === document.body) this.focus(this.find(focus));
    });
    const provider = providerOf(query.provider);
    return this.screen(el('header', '', el('h1', 'small', page.heading)), provider && this.providerLine(page, provider), isBrowsing && bar, grid);
  }

  private drawSearch(page: Extract<Page, { name: 'search' }>): HTMLElement {
    const field = this.focusable('field', el('input', 'search'));
    Object.assign(field, { type: 'text', value: page.text, placeholder: 'Search movies and TV shows' });
    const results = el('div', '');
    const search = () => {
      const text = field.value.trim();
      page.text = text;
      this.more = undefined;
      results.replaceChildren(...(text ? [this.grid({ list: 'search', kind: 'movie', text }, 'found')] : []));
    };
    let timer = 0;
    field.addEventListener('input', () => {
      clearTimeout(timer);
      timer = window.setTimeout(() => field.isConnected && field.value.trim() !== page.text && search(), TYPING);
    });
    if (page.text) search();
    return this.screen(this.header(el('h1', 'small', 'Search')), this.line([field]), results);
  }

  /** Lines of posters, with more arriving on the way down. */
  private grid(query: ExploreQuery, row: string, arrived: () => void = () => {}): HTMLElement {
    const shelf = this.explore.shelf(query);
    const grid = el('div', 'grid');
    const waiting = this.line([]);
    let shown = 0;
    const add = () => {
      // The last line waits for more titles until it is full.
      const end = shelf.hasMore ? shelf.titles.length - (shelf.titles.length % ACROSS) : shelf.titles.length;
      for (; shown < end; shown += ACROSS) {
        grid.insertBefore(this.line(shelf.titles.slice(shown, shown + ACROSS).map((title) => this.poster(title, row))), waiting);
      }
    };
    const more = () => {
      if (!shelf.hasMore || shelf.hasFailed) return;
      this.fill(waiting, shelf, shelf.titles.length + ACROSS * 3, () => {
        add();
        arrived();
        return shelf.titles.length ? [] : [el('span', 'quiet', 'Nothing found')];
      }, true);
    };
    grid.append(waiting);
    add();
    this.more = more;
    if (!shelf.titles.length) more();
    return grid;
  }

  /** Puts the titles of a list into a line, now or when they arrive. */
  private fill(line: HTMLElement, shelf: Shelf, count: number, draw: (shelf: Shelf) => HTMLElement[], always = false): void {
    if (shelf.titles.length && !always) return line.replaceChildren(...draw(shelf));
    line.replaceChildren(el('span', 'quiet', 'Loading'));
    void shelf.fill(count).then(() => {
      if (!line.isConnected) return;
      const hadFocus = line.contains(document.activeElement);
      if (shelf.hasFailed) {
        const again = button('pill', () => {
          shelf.hasFailed = false;
          this.fill(line, shelf, count, draw, always);
        }, 'Try again');
        line.replaceChildren(el('span', 'quiet', 'The Movie Database is not responding.'), again);
      } else line.replaceChildren(...draw(shelf));
      if (hadFocus || document.activeElement === document.body) this.focus(this.find(this.page.focus) ?? this.stage.querySelector<HTMLElement>(FIRST_CHOICE));
    });
  }

  private drawTitle(title: Title, page: Extract<Page, { name: 'title' }>): HTMLElement {
    const { titles } = this;
    const current = titles.current(title);
    const isInTorBox = title.files.length > 0;
    const root = this.lookUp(title);
    // The seasons of a show that is not in TorBox arrive with its details.
    const season = page.season ?? current?.season ?? (isInTorBox ? undefined : root?.seasons[0]);
    page.season = season;
    const about = season === undefined ? root : this.lookUp(title, season);
    const seasons = this.seasonsOf(title, about?.seasons.length ? about : root);
    const hasSpecials = seasons.includes(0);
    const specialsAbout = hasSpecials ? (season === 0 ? about : this.lookUp(title, 0)) : undefined;
    const allSpecials = hasSpecials ? this.specialsOf(title, specialsAbout, 'any') : [];
    const hasSpecialEpisodes = allSpecials.length > 0;
    const specials = hasSpecials ? this.specialsOf(title, specialsAbout, page.length ?? 'any') : [];
    const record = titles.record(title, current);
    const started = record && !record.watched && record.position >= 1;
    const episodes = season !== undefined && season !== 0 ? this.episodesOf(title, season, about) : [];
    const facts = [
      title.year && String(title.year),
      about?.certificate,
      title.kind === 'show'
        ? (() => {
            const count = seasons.filter((number) => number !== 0).length;
            return count > 0 && (count === 1 ? '1 season' : `${count} seasons`);
          })()
        : title.kind === 'folder' ? `${title.files.length} videos` : about?.minutes && length(about.minutes),
      title.rating && `★ ${title.rating.toFixed(1)}`,
      ...(title.genres ?? []).slice(0, 3),
    ].filter(Boolean) as string[];
    const label = `${started ? 'Resume' : 'Play'}${current ? ` S${current.season} E${current.episode}` : ''}`;
    const canAddon = this.addons.length > 0 && /^(?:movie|show):\d+(?:@\d+)?$/.test(title.id) && title.kind !== 'folder';
    const actions = !isInTorBox
      ? [
          canAddon
            ? first(this.withMenu(this.focusable('addon-play', button('pill', () => this.findStreams(title, current, season), el('span', 'label', icon('play'), 'Play'))), () => this.showPlayMenu(title, current)))
            : el('span', 'quiet', 'Not in TorBox'),
          this.keepButton(title),
          this.focusable('back', button('pill', () => this.back(), 'Back')),
        ]
      : title.kind !== 'folder' && [
          first(this.playButton('play', 'pill', title, current, el('span', 'label', icon('play'), label), started && el('span', 'left', timeLeft(record!.duration - record!.position)))),
          this.keepButton(title),
          started && this.focusable('beginning', button('pill', () => this.start(title, titles.version(title, current), 0), 'From the beginning')),
          titles.versions(title, current).length > 1 && this.focusable('files', button('pill', () => this.choose(title, current), 'Choose a file')),
        ];
    const screen = this.screen(
      el(
        'div',
        `about ${title.kind}`,
        el('h1', '', title.name),
        el('p', 'facts', facts.join('  ·  ')),
        actions && this.line(actions),
        // A title of the local library is saved without its description.
        (title.overview || root?.overview) && el('p', 'overview', title.overview || root!.overview!),
        about && about.cast.length > 0 && el('p', 'cast', `With ${about.cast.join(', ')}`),
      ),
      (seasons.length > 1 || (titles.canMark(title) && seasons.length > 0) || hasSpecials) &&
        this.line(
          [
            ...seasons.map((number) =>
              this.seasonButton(title, number, number === season, () => this.showSeason(page, number)),
            ),
            hasSpecialEpisodes && this.lengthButton(page),
          ].filter(Boolean) as HTMLElement[],
        ),
      season !== undefined &&
        (season !== 0 || specials.length > 0 || (page.length ?? 'any') !== 'any') &&
        this.line(
          (season === 0 ? specials : episodes).length
            ? (season === 0 ? specials : episodes).map((episode) =>
                this.episode(title, { season, episode }, about, current?.season === season && current.episode === episode),
              )
            : [el('p', 'nothing quiet', 'Nothing matches this length.')],
        ),
      hasSpecials &&
        season !== 0 &&
        hasSpecialEpisodes &&
        el(
          'section',
          'specials',
          el('h2', '', 'Specials'),
          this.line(
            specials.length
              ? specials.map((episode) => this.episode(title, { season: 0, episode }, specialsAbout, current?.season === 0 && current.episode === episode))
              : [el('p', 'nothing quiet', 'Nothing matches this length.')],
          ),
        ),
      ...(title.kind === 'folder' ? this.drawFiles(title) : []),
    );
    if (title.backdrop) screen.prepend(el('div', 'backdrop', picture(title.backdrop, 'w1280')));
    const art = title.backdrop && frostedArt(`${PICTURES}/w300${title.backdrop}`);
    if (art) this.art = art;
    return screen;
  }

  /** The seasons in TorBox and The Movie Database, with Specials last. */
  private seasonsOf(title: Title, root: About | undefined): number[] {
    const all = new Set([...this.titles.seasons(title), ...(root?.seasons ?? [])]);
    return Array.from(all).sort((a, b) => (a || Infinity) - (b || Infinity));
  }

  /** The episodes in TorBox and The Movie Database, in order. */
  private episodesOf(title: Title, season: number, about: About | undefined): number[] {
    const all = new Set(this.titles.episodes(title, season));
    for (const { number } of about?.episodes ?? []) all.add(number);
    return Array.from(all).sort((a, b) => a - b);
  }

  /** The Specials whose length matches the chosen filter. */
  private specialsOf(title: Title, about: About | undefined, length: SpecialLength): number[] {
    return this.episodesOf(title, 0, about).filter((number) => {
      const minutes = about?.episodes.find((episode) => episode.number === number)?.minutes;
      if (length === 'any' || minutes === undefined) return true;
      if (length === 'short') return minutes < 30;
      if (length === 'medium') return minutes >= 30 && minutes <= 60;
      return minutes > 60;
    });
  }

  private lengthButton(page: Extract<Page, { name: 'title' }>): HTMLElement {
    const current = SPECIAL_LENGTHS.find(({ value }) => value === (page.length ?? 'any')) ?? SPECIAL_LENGTHS[0];
    return this.focusable(
      'length',
      button(current.value === 'any' ? 'season filter' : 'season chosen', () => {
        this.show('Length', () =>
          SPECIAL_LENGTHS.map(({ value, name }) => {
            const isCurrent = value === (page.length ?? 'any');
            const item = this.item(`${isCurrent ? '✓ ' : ''}${name}`, () => {
              page.length = value;
              this.choosing = undefined;
              this.draw();
            });
            return isCurrent ? first(item) : item;
          }),
        );
      }, current.name),
    );
  }

  private seasonButton(title: Title, number: number, isChosen: boolean, press: () => void): HTMLElement {
    const node = this.focusable(`season:${number}`, button(isChosen ? 'season chosen' : 'season', press, number ? `Season ${number}` : 'Specials'));
    return this.titles.canMark(title) ? this.withMenu(node, () => this.showSeasonMenu(title, number)) : node;
  }

  private showSeason(page: Extract<Page, { name: 'title' }>, season: number): void {
    page.season = season;
    this.draw();
  }

  private drawFiles(title: Title): HTMLElement[] {
    const rows: HTMLElement[] = [];
    const files = [...title.files].sort((a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }));
    for (let at = 0; at < files.length; at += 3) {
      rows.push(
        this.line(
          files.slice(at, at + 3).map((file) => {
            const node = this.focusable(file.file, button('card', () => this.start(title, file), el('span', 'name', file.title), this.progress(this.titles.watched[file.file]) ?? el('span', 'left', file.detail)));
            this.withMenu(node, () => this.showFileMenu(title, file));
            return at === 0 && file === files[0] ? first(node) : node;
          }),
        ),
      );
    }
    return rows;
  }

  private drawChoice({ heading, items }: { heading: string; items: () => HTMLElement[] }): HTMLElement {
    return el('div', 'choice', el('div', 'files', el('h2', '', heading), ...items().map((item) => el('div', 'line', item))));
  }

  // Parts

  private screen(...children: Child[]): HTMLElement {
    const node = el('main', '', ...children);
    node.dataset.page = this.pageName;
    return node;
  }

  /** The top of a main page, with the icon of the profile at the end. It is reached with Up. */
  private header(...children: Child[]): HTMLElement {
    const { profile } = this;
    const icon = profile && this.focusable('who', button('whose', () => this.openProfiles(), avatar(profile)));
    icon?.setAttribute('aria-label', `Profile: ${profile!.name}`);
    return el('header', '', ...children, icon && el('div', 'line', icon));
  }

  /** Buttons beside each other. Up and down move between lines. */
  private line(children: Child[]): HTMLElement {
    return el('div', 'line', ...children);
  }

  /** Posters under a heading. The button beside the heading is reached with Up, so that Down goes straight from row to row. */
  private row(name: string, children: HTMLElement[], viewAll?: () => void): HTMLElement {
    const heading = el('div', 'heading', el('h2', '', name), viewAll && this.focusable(`view:${name}`, button('season filter', viewAll, 'View all')));
    if (viewAll) heading.classList.add('line');
    return el('section', '', heading, this.line(children));
  }

  private focusable<Node extends HTMLElement>(id: string, node: Node): Node {
    node.dataset.id = id;
    return node;
  }

  private poster(title: Title, row: string): HTMLElement {
    // A title from Explore can be in TorBox too.
    const known = this.titles.get(title.id);
    const record = title.kind === 'movie' ? this.titles.record(known ?? title) : undefined;
    const isDone = this.titles.isDone(known ?? title);
    const node = this.focusable(
      `${row}:${title.id}`,
      button(
        'poster',
        () => this.open({ name: 'title', id: title.id }),
        el('span', 'picture', el('span', 'tile', title.name), title.poster && picture(title.poster, 'w342'), record && !record.watched && record.position >= 60 && track(record.position / record.duration), ...watchedMark(isDone)),
        el('span', 'name', title.name),
        this.page.name !== 'home' && this.page.name !== 'all' && el('span', 'left', [title.year, known && 'in TorBox'].filter(Boolean).join(', ')),
      ),
    );
    // A card of a title in TorBox has what can be played and marked. Another one has the same without its files.
    if (known?.files.length) return this.withMenu(node, () => this.showCardMenu(known));
    if (this.canKeep(title)) return this.withMenu(node, () => this.showCardMenu(title));
    return node;
  }

  /** The next episode of a show. One that is not in TorBox is found in the same way as by the player's Next episode button. */
  private nextCard({ next, known }: Extract<ShelfItem, { next: NextCard }>): HTMLElement {
    const place = { season: next.season, episode: next.episode };
    const title = known?.title ?? this.showOf(next);
    const release = known ? undefined : releaseText(next.release);
    const press = () => {
      if (known) return this.start(title, known.file, undefined, place);
      if (release) return this.openShow(title);
      if (this.canAddon(title)) return this.findStreams(title, place, undefined, { prefer: next.provider });
      this.note = 'The next episode is not in your library, and no Stremio addons are set up.';
      this.draw();
    };
    const node = button(
      'still',
      press,
      el('span', 'picture', el('span', 'tile', title.name), title.backdrop && picture(title.backdrop, 'w780')),
      el('span', 'name', title.name),
      el('span', 'left', `S${next.season} E${next.episode}, ${release ?? `Next episode${known ? '' : ', not in TorBox'}`}`),
    );
    first(this.focusable(`next:${next.show}`, node));
    return this.withMenu(node, () => (known ? this.showContinueMenu(title, known.file, place) : this.showNextMenu(title, next)));
  }

  /** The show in the library or from Explore, or one made from what Trakt says about it. */
  private showOf({ show, name, backdrop }: NextCard): Title {
    const id = `show:${show}`;
    return this.titles.list.find((title) => title.id === id || title.id.startsWith(`${id}@`)) ?? this.explore.seen.get(id) ?? this.local.get(id) ?? { id, kind: 'show', name, backdrop, added: 0, files: [] };
  }

  private openShow(title: Title): void {
    if (!this.titles.get(title.id)) this.explore.seen.set(title.id, title);
    this.open({ name: 'title', id: title.id });
  }

  /** What can be done with a next episode that is not in TorBox. */
  private showNextMenu(title: Title, { season, episode }: NextCard): void {
    this.show(`${title.name}, S${season} E${episode}`, () => [
      this.keepItem(title),
      this.item('Go to show', () => {
        this.choosing = undefined;
        this.openShow(title);
      }),
      this.canAddon(title) && this.item('Stremio Addons', () => this.findStreams(title, { season, episode })),
      ...this.markItems(title, { place: { season, episode } }),
      this.item('Remove from Continue Watching', () => {
        this.choosing = undefined;
        this.draw();
        this.stopContinuing(title);
      }),
    ].filter(Boolean) as HTMLElement[]);
  }

  /** Forgets where the title's started files were left. A next episode that has been watched before keeps its mark. */
  private stopContinuing(title: Title): void {
    const show = Number(/^show:(\d+)/.exec(title.id)?.[1]);
    if (show) void call(`${SERVICE}/hideNext`, { show });
    const id = title.id.replace(/@\d+$/, '');
    // Also what played through an addon's own link, so that an older episode does not take its place.
    const links = Object.keys(this.titles.watched)
      .filter((file) => {
        const item = linkedItem(file);
        return item && `${item.kind}:${item.number}` === id;
      })
      .map((file) => ({ ...(title.files[0] ?? {}), file, title: this.cards.find((card) => card.file === file)?.title ?? title.name }) as TitleFile);
    this.markFiles(title, title.files.concat(links).filter((other) => this.isStarted(other)), false);
  }

  /** A title that plays through an addon's own link, as the library, Explore or The Movie Database know it. */
  private linkedTitle(card: Card): { title: Title; place?: Place } | undefined {
    const item = linkedItem(card.file);
    if (!item) return undefined;
    const id = `${item.kind}:${item.number}`;
    const found = this.titles.list.find((title) => title.id === id || title.id.startsWith(`${id}@`)) ?? this.explore.seen.get(id) ?? this.local.get(id);
    if (!found) {
      const title: Title = { id, kind: item.kind, name: card.folder || card.title, added: 0, files: [] };
      this.explore.seen.set(id, title);
      void call(`${SERVICE}/details`, { id }).then((reply) => {
        if (!reply.details) return;
        this.explore.seen.set(id, { ...title, ...reply.details, name: reply.details.name ?? title.name });
        if (this.page.name === 'home') this.changed();
      });
    }
    return { title: found ?? this.explore.seen.get(id)!, place: item.kind === 'show' ? { season: item.season!, episode: item.episode! } : undefined };
  }

  /** Opens the streams for a title that played through an addon's own link, when the addons can be asked for it. */
  streamsFor(file: string, name: string): (() => void) | undefined {
    const known = this.linkedTitle({ file, title: name, folder: name, position: 0, duration: 0, changed: 0 });
    return known && this.canAddon(known.title) ? () => this.findStreams(known.title, known.place) : undefined;
  }

  /** The card of a title that plays through an addon's own link, which is asked for the video again. */
  private linkCard(card: Card, { title, place }: { title: Title; place?: Place }): HTMLElement {
    const node = button(
      'still',
      () => this.play({ file: card.file, title: card.title, folder: card.folder, next: [] }),
      el('span', 'picture', el('span', 'tile', title.name), title.backdrop && picture(title.backdrop, 'w780'), track(card.duration ? card.position / card.duration : 0)),
      el('span', 'name', title.name),
      el('span', 'left', (place ? `S${place.season} E${place.episode}, ` : '') + (card.next ? 'Next episode' : timeLeft(card.duration - card.position))),
    );
    first(this.focusable(`continue:${card.file}`, node));
    const mark = (watched: boolean) => {
      this.choosing = undefined;
      this.draw();
      void call(`${SERVICE}/mark`, { files: [{ file: card.file, title: card.title, folder: card.folder }], watched });
    };
    return this.withMenu(node, () => this.show(title.name + (place ? `, S${place.season} E${place.episode}` : ''), () =>
      [
        this.item('Play from the beginning', () => this.play({ file: card.file, title: card.title, folder: card.folder, position: 0, next: [] })),
        this.item(title.kind === 'show' ? 'Go to show' : 'Go to movie', () => {
          this.choosing = undefined;
          this.openShow(title);
        }),
        this.canAddon(title) && this.item('Stremio Addons', () => this.findStreams(title, place)),
        this.item('Mark as watched', () => mark(true)),
        this.item('Remove from Continue Watching', () => this.stopContinuing(title)),
      ].filter(Boolean) as HTMLElement[]));
  }

  private continueCard(card: Card): HTMLElement {
    const linked = this.linkedTitle(card);
    if (linked) return this.linkCard(card, linked);
    const known = this.titles.of(card.file);
    const file = known?.file;
    const label = file?.season === undefined ? '' : `S${file.season} E${file.episodes![0]}, `;
    const press = () =>
      known ? this.start(known.title, known.file) : this.play({ file: card.file, title: card.title, folder: card.folder, next: [] });
    const node = button(
      'still',
      press,
      el('span', 'picture', el('span', 'tile', known?.title.name ?? card.title), known?.title.backdrop && picture(known.title.backdrop, 'w780'), track(card.duration ? card.position / card.duration : 0)),
      el('span', 'name', known?.title.name ?? card.title),
      el('span', 'left', label + (card.next ? 'Next episode' : timeLeft(card.duration - card.position))),
    );
    first(this.focusable(`continue:${card.file}`, node));
    if (!known) return node;
    // A video in a folder is on its own here.
    const at = file!.season === undefined ? undefined : { season: file!.season, episode: file!.episodes![0] };
    return this.withMenu(node, () => (known.title.kind === 'folder' ? this.showFileMenu(known.title, known.file) : this.showContinueMenu(known.title, known.file, at)));
  }

  private episode(title: Title, place: Place, about: About | undefined, isCurrent: boolean): HTMLElement {
    const known = about?.episodes.find((episode) => episode.number === place.episode);
    const record = this.titles.record(title, place);
    const still = known?.still ?? title.backdrop;
    const aired = known?.aired ? longDate(known.aired) : '';
    const node = this.playButton(
      `episode:${place.season}:${place.episode}`,
      'still episode',
      title,
      place,
      el('span', 'picture', el('span', 'tile', `Episode ${place.episode}`), still && picture(still, 'w300'), record && !record.watched && record.position >= 1 && track(record.position / record.duration), ...watchedMark(!!record?.watched)),
      el('span', 'left', `Episode ${place.episode}${known?.minutes ? `, ${length(known.minutes)}` : ''}`),
      aired && el('span', 'air', `First released ${aired}`),
      el('span', 'name', known?.name ?? this.titles.version(title, place)?.title ?? ''),
      known?.overview && el('span', 'overview', known.overview),
    );
    if (isCurrent) node.classList.add('current');
    return node;
  }

  /** Plays the usual file. Holding OK lists every file, or what else can be done with an episode.
   *  For a title or episode that is not in TorBox, it asks the Stremio addons instead. */
  private playButton(id: string, className: string, title: Title, place: Place | undefined, ...children: Child[]): HTMLElement {
    const file = title.files.length ? this.titles.version(title, place) : undefined;
    if (!file) {
      const canAddon = this.canAddon(title);
      const node = this.focusable(id, button(className, () => canAddon && this.findStreams(title, place), ...children));
      return canAddon || this.titles.canMark(title) ? this.withMenu(node, () => this.showPlayMenu(title, place)) : node;
    }
    const node = this.focusable(id, button(className, () => this.start(title, file, undefined, place), ...children));
    return this.withMenu(node, () => this.showPlayMenu(title, place));
  }

  /** Holding OK on the button opens something else. */
  private withMenu(node: HTMLElement, open: () => void): HTMLElement {
    node.dataset.hold = '';
    node.addEventListener('hold', open);
    return node;
  }

  private progress(record?: { position: number; duration: number; watched: boolean }): HTMLElement | undefined {
    if (record?.watched) return el('span', 'left', 'Watched');
    if (!record || record.position < 1 || !record.duration) return undefined;
    return el('span', 'progress', el('span', 'left', timeLeft(record.duration - record.position)), track(record.position / record.duration));
  }

  // Actions

  private choose(title: Title, place?: Place): void {
    const usual = title.kind === 'show' && !place ? undefined : this.titles.version(title, place);
    this.show(`Files for ${title.name}${place ? `, S${place.season} E${place.episode}` : ''}`, () =>
      this.titles.versions(title, place).map((file) =>
        button('file', () => this.start(title, file, undefined, place), el('span', 'detail', (file === usual ? '✓ ' : '') + file.detail), el('span', 'quiet', file.name)),
      ),
    );
  }

  private show(heading: string, items: () => HTMLElement[]): void {
    if (!this.choosing && !this.streams) this.remember();
    this.choosing = { heading, items };
    this.draw();
  }

  /** The mark items of a title, an episode or a season. */
  private markItems(card: Title, range: Range): HTMLElement[] {
    const { titles } = this;
    if (!titles.canMark(card)) return [];
    // Without the list of episodes, it is not known whether all of them have been watched. The menu follows when it arrives.
    const isWhole = titles.isWhole(card, range);
    if (!isWhole || !titles.isWhole(card, 'all')) this.askList(card);
    const title = titles.forMarks(card, range);
    const kind = title.kind === 'folder' ? 'all' : range === 'all' ? (title.kind === 'show' ? 'show' : '') : 'season' in range ? (range.season ? `season ${range.season}` : 'specials') : '';
    const mark = (state: string) => ['Mark', kind, 'as', state].filter(Boolean).join(' ');
    const isWatched = titles.isWatched(title, range);
    const end = range === 'all' || 'upTo' in range ? undefined : titles.end(title, range);
    return [
      (!isWhole || (!isWatched && titles.toMark(title, range, true).length > 0)) && this.item(mark('watched'), () => void this.mark(card, range, true)),
      (isWatched || titles.hasStarted(title, range)) && this.item(mark('unwatched'), () => void this.mark(card, range, false)),
      end && !(titles.isWhole(card, 'all') && titles.isWatched(title, { upTo: end })) && this.item('Mark all up to here as watched', () => void this.mark(card, { upTo: end }, true)),
    ].filter(Boolean) as HTMLElement[];
  }

  /** Only what The Movie Database knows can be in the local library. */
  private canKeep(title: Title): boolean {
    return !!localId(title.id);
  }

  private keep(title: Title): void {
    this.choosing = undefined;
    this.local.keep(title, !this.local.has(title.id));
    this.draw();
  }

  /** Adds a title to the local library, or removes it. It comes directly below Play in the menus. */
  private keepItem(title: Title): HTMLElement | false {
    return this.canKeep(title) && this.item(this.keepName(title), () => this.keep(title));
  }

  private keepButton(title: Title): HTMLElement | false {
    return this.canKeep(title) && this.focusable('keep', button('pill', () => this.keep(title), this.keepName(title)));
  }

  private keepName(title: Title): string {
    return this.local.has(title.id) ? 'Remove from Library' : 'Add to Library';
  }

  /** What can be done with a title card of the library or Explore. */
  private showCardMenu(title: Title): void {
    const isInTorBox = title.files.length > 0;
    const current = isInTorBox && title.kind === 'show' ? this.titles.current(title) : undefined;
    const file = isInTorBox && title.kind !== 'folder' ? this.titles.version(title, current) : undefined;
    this.show(title.name, () => [
      file && this.item(`Play${current ? ` S${current.season} E${current.episode}` : ''}`, () => this.start(title, file, undefined, current)),
      this.keepItem(title),
      isInTorBox && this.item('TorBox', () => this.choose(title, current)),
      this.canAddon(title) && this.item('Stremio Addons', () => this.findStreams(title, current)),
      ...this.markItems(title, 'all'),
    ].filter(Boolean) as HTMLElement[]);
  }

  /** What can be done with a video in Continue Watching. A show also offers its page. */
  private showContinueMenu(title: Title, file: TitleFile, place: Place | undefined): void {
    const range: Range = place ? { place } : 'all';
    const heading = title.name + (place ? `, S${place.season} E${place.episode}` : '');
    this.show(heading, () => [
      this.item('Play from the beginning', () => this.start(title, file, 0, place)),
      this.keepItem(title),
      title.kind === 'show' && place && this.item('Go to show', () => {
        this.choosing = undefined;
        this.open({ name: 'title', id: title.id });
      }),
      title.files.length > 0 && this.item('TorBox', () => this.choose(title, place)),
      this.canAddon(title) && this.item('Stremio Addons', () => this.findStreams(title, place)),
      ...this.markItems(title, range),
      this.item('Remove from Continue Watching', () => this.stopContinuing(title)),
    ].filter(Boolean) as HTMLElement[]);
  }

  /** What can be done with a play button, of a movie, an episode or the title page. */
  private showPlayMenu(title: Title, place: Place | undefined): void {
    const usual = this.titles.version(title, place);
    const range: Range = place ? { place } : 'all';
    const heading = title.name + (place ? `, S${place.season} E${place.episode}` : '');
    this.show(heading, () => [
      this.keepItem(title),
      usual && this.item('TorBox', () => this.choose(title, place)),
      this.canAddon(title) && this.item('Stremio Addons', () => this.findStreams(title, place)),
      usual && this.item('Play from the beginning', () => this.start(title, usual, 0, place)),
      ...this.markItems(title, range),
      usual && this.titles.shelf(this.cards, this.upNext).some((item) => ('card' in item ? item.card.file : item.known?.file.file) === usual.file) && this.item('Remove from Continue Watching', () => this.stopContinuing(title)),
    ].filter(Boolean) as HTMLElement[]);
  }

  /** What can be done with a season: mark its episodes, or its end, as watched. */
  private showSeasonMenu(title: Title, season: number): void {
    this.show(title.name + (season ? `, season ${season}` : ', specials'), () => this.markItems(title, { season }));
  }

  /** What can be done with one video of a folder. */
  private showFileMenu(title: Title, file: TitleFile): void {
    const record = this.titles.watched[file.file];
    this.show(file.title, () =>
      [
        this.item('Play from the beginning', () => this.start(title, file, 0)),
        !record?.watched && this.item('Mark as watched', () => this.markFiles(title, [file], true)),
        (record?.watched || this.isStarted(file)) && this.item('Mark as unwatched', () => this.markFiles(title, [file], false)),
      ].filter(Boolean) as HTMLElement[],
    );
  }

  private isStarted({ file }: TitleFile): boolean {
    const record = this.titles.watched[file];
    return !!record && !record.watched && (record.position > 0 || !!record.next);
  }

  private item(name: string, action: () => void): HTMLElement {
    return button('file', action, el('span', 'detail', name));
  }

  /** Marks a title or a part of it, also what is not in TorBox. The list of episodes is loaded first. */
  private async mark(title: Title, range: Range, watched: boolean): Promise<void> {
    this.choosing = undefined;
    this.draw();
    const isWhole = !watched || this.titles.isWhole(title, range) || (await this.loadList(title));
    if (this.isClosed) return;
    const files = this.titles.toMark(this.titles.forMarks(title, range), range, watched);
    if (files.length) this.sendMarks(title, files, watched);
    if (isWhole) return;
    this.show(title.name, () => [
      el('p', 'quiet', `The list of episodes could not be loaded, so ${files.length ? 'some episodes were not' : 'nothing was'} marked. Try again in a moment.`),
      this.item('OK', () => this.back()),
    ]);
  }

  /** Whether every episode of a show is known now. */
  private loadList(title: Title): Promise<boolean> {
    if (this.titles.lists.has(title.id)) return Promise.resolve(true);
    const waiting = this.asked.get(title.id);
    if (waiting) return waiting;
    const asked = call(`${SERVICE}/episodes`, { id: title.id }).then((reply) => {
      this.asked.delete(title.id);
      const seasons: SeasonList[] | undefined = reply.returnValue ? reply.seasons : undefined;
      if (seasons) this.titles.lists.set(title.id, seasons);
      return !!seasons;
    });
    this.asked.set(title.id, asked);
    return asked;
  }

  /** Asks for the episodes of a show, and draws the ticks and the open menu again when they arrive. */
  private askList(title: Title): void {
    if (!this.hasMovieKey || this.asked.has(title.id)) return;
    void this.loadList(title).then((isKnown) => {
      if (!isKnown || this.isClosed) return;
      const { choosing } = this;
      const chosen = choosing && document.activeElement?.textContent;
      this.changed();
      if (!choosing || this.choosing !== choosing) return;
      const same = Array.from(this.stage.querySelectorAll<HTMLElement>('.choice:last-child button')).find((node) => node.textContent === chosen);
      if (same) this.focus(same);
    });
  }

  /** The service answers with a new snapshot, which draws the page again. */
  private markFiles(title: Title, files: TitleFile[], watched: boolean): void {
    this.choosing = undefined;
    this.draw();
    this.sendMarks(title, files, watched);
  }

  private sendMarks(title: Title, files: TitleFile[], watched: boolean): void {
    void call(`${SERVICE}/mark`, { files: files.map(({ file, title: name }) => ({ file, title: name, folder: title.name })), watched });
  }

  private start(title: Title, file: TitleFile, position?: number, place?: Place): void {
    if (position === undefined && title.kind !== 'folder') {
      const last = this.titles.latest(title, place ?? (file.season === undefined ? undefined : { season: file.season, episode: file.episodes![0] }));
      position = startOf(file.file, this.titles.watched[last ?? ''], last);
    }
    this.play({ file: file.file, title: this.fullName(title, file), folder: title.name, position, srt: file.srt, next: this.titles.following(file.file) });
  }

  /** With the episode's name, when the title's page has looked it up. */
  private fullName(title: Title, file: TitleFile): string {
    const episode = this.about.get(`${title.id}/${file.season}`)?.episodes.find(({ number }) => number === file.episodes?.[0])?.name;
    return episode && file.season !== undefined && !/^Episode \d+$/.test(episode) ? `${file.title} · ${episode}` : file.title;
  }

  /** What is known now. The rest is asked for, and drawn when it arrives. */
  private lookUp(title: Title, season?: number): About | undefined {
    const id = `${title.id}/${season ?? ''}`;
    const known = this.about.get(id);
    if (!known) {
      this.about.set(id, { cast: [], seasons: [], episodes: [] });
      void call(`${SERVICE}/about`, { id: title.id, season }).then((reply) => {
        if (!reply.returnValue) return void this.about.delete(id);
        this.about.set(id, reply.about);
        const { page } = this;
        if (page.name === 'title' && page.id === title.id) this.changed();
      });
    }
    return known;
  }

  // Remote

  move(direction: Direction, isHeld: boolean): void {
    if (this.streams) this.streams.isTouched = true;
    const area = this.streams || this.choosing ? this.stage.querySelector('.choice:last-child')! : this.stage;
    const from = document.activeElement as HTMLElement | null;
    const line = from?.closest<HTMLElement>('.line');
    if (!from || !line) return this.focus(area.querySelector<HTMLElement>(FIRST_CHOICE));
    if (direction === 'left' || direction === 'right') {
      const all = Array.from(line.querySelectorAll('button'));
      return this.focus(all[all.indexOf(from as HTMLButtonElement) + (direction === 'left' ? -1 : 1)], isHeld);
    }
    // A line can be waiting for its titles.
    const lines = Array.from(area.querySelectorAll<HTMLElement>('.line')).filter((other) => other.querySelector('button, input'));
    const at = lines.indexOf(line);
    const step = direction === 'up' ? -1 : 1;
    let next = lines[at + step];
    if (step > 0 && next?.classList.contains('heading')) next = lines[at + 2];
    if (next) this.focus(this.nearest(next, from), isHeld);
    else if (direction === 'up') this.stage.querySelector('.library')?.scrollTo({ top: 0, behavior: 'smooth' });
    if (direction === 'down' && at >= lines.length - 3) this.showMore();
  }

  /** The episode to carry on with, the chosen season, or else the button closest to straight above or below. */
  private nearest(line: HTMLElement, from: HTMLElement): HTMLElement | null {
    const chosen = line.querySelector<HTMLElement>('.current, .chosen');
    if (chosen) return chosen;
    const middle = (node: HTMLElement) => node.getBoundingClientRect().left + node.offsetWidth / 2;
    const target = middle(from);
    const all = Array.from(line.querySelectorAll<HTMLElement>('button, input'));
    return all.sort((a, b) => Math.abs(middle(a) - target) - Math.abs(middle(b) - target))[0] ?? null;
  }

  private showMore(): void {
    const { page } = this;
    this.more?.();
    if (page.name !== 'all' || page.shown >= this.titles.list.length) return;
    const screen = this.stage.querySelector('.library')!;
    const all = this.group(page.kind).filter((title) => shows(title, page.filter, this.titles));
    for (let at = page.shown; at < Math.min(all.length, page.shown + AT_ONCE); at += ACROSS) {
      screen.append(this.line(all.slice(at, at + ACROSS).map((title) => this.poster(title, page.kind))));
    }
    page.shown += AT_ONCE;
  }

  private focus(node: HTMLElement | null | undefined, isHeld = false): void {
    if (!node) return;
    node.focus({ preventScroll: true });
    const line = node.closest<HTMLElement>('.line');
    const page = this.stage.querySelector<HTMLElement>('.library');
    // Lines that fit on the screen from the top keep what is above them there.
    const isFirst = !!line && !!page?.contains(line) && line.getBoundingClientRect().bottom + page.scrollTop <= 1000;
    if (isFirst) this.stage.querySelector('.library')?.scrollTo({ top: 0 });
    node.scrollIntoView({ block: isFirst ? 'nearest' : 'center', inline: 'center', behavior: isHeld ? 'auto' : 'smooth' });
  }
}

function first<Node extends HTMLElement>(node: Node): Node {
  node.dataset.first = '';
  return node;
}

/** Darkens a picture, with an amber tick with a black border in its corner. */
function watchedMark(isWatched: boolean): HTMLElement[] {
  if (!isWatched) return [];
  const node = el('span', 'watched');
  node.setAttribute('role', 'img');
  node.setAttribute('aria-label', 'Watched');
  const tick = 'M8 26 20 38 44 10';
  node.innerHTML = `<svg viewBox="0 0 52 48" fill="none" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${tick}" stroke="#000" stroke-width="14"/><path d="${tick}" stroke="#FFB020" stroke-width="7"/></svg>`;
  return [node];
}

/** Lies over a tile with the name, which shows when there is no picture. */
function picture(path: string, size: string): HTMLImageElement {
  const node = el('img');
  node.loading = 'lazy';
  node.alt = '';
  node.addEventListener('error', () => node.remove());
  node.src = `${PICTURES}/${size}${path}`;
  return node;
}

function track(share: number): HTMLElement {
  const fill = el('span', 'fill');
  fill.style.width = `${Math.min(1, share || 0) * 100}%`;
  return el('span', 'track', fill);
}

function length(minutes: number): string {
  return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
}

/** A date such as 2020-03-01, written out in the device's language. */
function longDate(text: string): string {
  const date = new Date(`${text}T12:00:00Z`);
  return Number.isNaN(date.getTime()) ? '' : date.toLocaleDateString(undefined, { dateStyle: 'long' });
}
