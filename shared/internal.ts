import type { DebridService, Appearance, Control, FileRef, FailReason, Handoff, PlaybackState, Profile, StremioAddon, Subtitle, Title, UpNextEpisode } from './protocol';

/** What the background service tells the TV app, over the `events` subscription. */
export type AppEvent =
  | { event: 'snapshot'; tvName: string; cards: Card[]; hasKey: boolean; library: string; local: number; stremio?: StremioAddon[]; upNext?: NextCard[]; youTube?: boolean; twitch?: TwitchCard; profile: string; profiles: ProfileCard[] }
  | { event: 'look'; look?: Appearance }
  | { event: 'pairing'; code: string | null }
  | { event: 'handoff'; handoff: Handoff; profile: string }
  | { event: 'control'; control: Control };

/** A profile, with its iPads and iPhones. */
export interface ProfileCard extends Profile {
  devices: { id: string; name: string }[];
}

/** Twitch on this TV, as one profile chose it. */
export interface TwitchCard {
  isOn: boolean;
  /** What the button opens: a Twitch app, or the live channels in AirTV. */
  opens: 'live' | 'app';
  /** The ID of the app. Empty for Twitch's own. */
  app: string;
  /** The name of the account that is signed in. */
  account?: string;
  /** A device gave the Client ID that signing in needs. */
  canSignIn: boolean;
  /** The channels that played here last, newest first. */
  channels: string[];
}

/** A followed channel that is live. */
export interface LiveChannel {
  channel: string;
  /** As the channel writes it. */
  name: string;
  title: string;
  game: string;
  viewers: number;
  picture: string;
}

/** The next episode of a show, for Continue Watching. */
export interface NextCard extends UpNextEpisode {
  /** The addon that the show's last video from an addon came from. */
  provider?: string;
}

/** One Continue Watching card. */
export interface Card extends FileRef {
  folder: string;
  position: number;
  duration: number;
  /** Milliseconds since 1970. */
  changed: number;
  /** The next episode after a play added on another device, not watched here yet. */
  next?: boolean;
}

/** How far a file has been watched. */
export interface Watched {
  position: number;
  duration: number;
  watched: boolean;
  changed: number;
  /** The next episode to watch after a play added on another device. */
  next?: boolean;
}

/** What the list of addon streams shows. It stays that way for every title, until it is changed. */
export interface StreamFilter {
  service?: DebridService;
  /** The addon's address. */
  addon?: string;
}

/** Which titles the library shows: the ones added by hand, or everything in TorBox. */
export type LibrarySource = 'local' | 'torbox';

/** What The Movie Database adds to a title's page. */
export interface About {
  overview?: string;
  minutes?: number;
  certificate?: string;
  cast: string[];
  /** Every season of a show, with the specials last. */
  seasons: number[];
  /** The episodes of the season asked for. */
  episodes: { number: number; name: string; overview: string; still?: string; minutes?: number; aired?: string }[];
}

/** The episodes of a season, for marking them as watched. */
export interface SeasonList {
  season: number;
  /** `aired` is a date such as 2020-03-01. */
  episodes: { number: number; aired?: string }[];
}

/** A part of a video that can be skipped. Times are in seconds. */
export interface SkipPart {
  kind: 'recap' | 'intro' | 'preview' | 'credits';
  start: number;
  end: number;
  /** Nothing comes after it. */
  isLast: boolean;
}

/** An English subtitle found online that the TV can show. */
export interface FoundSubtitle {
  /** As in `Handoff.subtitle`. */
  subtitle: Subtitle;
  /** The release it was made for. */
  release: string;
  /** Lined up with the times of the video's own subtitles. */
  isSynced: boolean;
}

/** A list of titles at The Movie Database. The iPad app has the same ones in Explore.swift. */
export interface ExploreQuery {
  list: 'trending' | 'cinemas' | 'rated' | 'home' | 'soon' | 'episodes' | 'gems' | 'like' | 'browse' | 'search';
  kind: 'movie' | 'show';
  /** For `like`: the title's number. */
  like?: number;
  genre?: number;
  /** The first year of ten, such as 1970. */
  decade?: number;
  /** The Movie Database's name for it, such as "time travel". */
  theme?: string;
  /** The lowest rating, from 0 to 10. */
  rating?: number;
  language?: string;
  /** The `id` of one of the providers in providers.ts. */
  provider?: string;
  text?: string;
}

export interface ExplorePage {
  /** None of them have files. */
  titles: Title[];
  hasMore: boolean;
  genres: { id: number; name: string }[];
}

/** What the TV app tells the background service. */
export interface AppReport {
  visible: boolean;
  state: PlaybackState;
  /** The profile that the video in `state` was started for. */
  profile?: string;
  started?: { file: string; position: number; loadTime: number };
  failed?: { file: string; reason: FailReason };
}
