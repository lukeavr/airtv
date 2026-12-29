/** Messages between the iPad or iPhone and the TV. See "Messages" in the functional spec. */

export const VERSION = 1;

export interface Track {
  language: string;
  name: string;
  format: string;
}

export interface Tracks {
  audio: Track[];
  /** Text subtitles only. The TV cannot show image subtitles. */
  text: Track[];
}

export interface FileRef {
  file: string;
  title: string;
}

/**
 * `off`, `text:<place among text tracks>`, `srt:<file ID>`, or an English one found online: `web:auto` to find it,
 * and `web:<file>:<shift in milliseconds>:<speed>` once it is found. See `subtitles.ts`.
 */
export type Subtitle = string;

export interface Handoff {
  /**
   * Permanent ID, such as `torrent:123:4`, or `link:…` for a title that plays through an addon's own link (see `linkFile`). A live channel on Twitch is `twitch:<channel>`. That one has an empty `link`, because each TV
   * asks Twitch for its own, and no position or duration.
   */
  file: string;
  link: string;
  title: string;
  folder: string;
  /** Seconds. */
  position: number;
  duration: number;
  audio: number;
  subtitle: Subtitle;
  srt: FileRef[];
  next: FileRef[];
  tracks: Tracks;
  deviceName: string;
  /** When the iPad reaches `position`, on the TV's clock. Left out when the iPad is paused. */
  playAt?: number;
  /** Where the video came from, when its title is not in the library on the TV. */
  source?: StreamSource;
  /** The person agreed to stop another profile's video. */
  replaces?: boolean;
  /** What a live channel offers. Only between the TV's service and its app. */
  qualities?: LiveQuality[];
}

export interface LiveQuality {
  /** Such as `1080p60`. */
  name: string;
  link: string;
}

/** A title or episode that a video belongs to, with the addon it was chosen from when it came from Stremio. */
export interface StreamSource {
  /** Such as `show:7` or `movie:5`. */
  id: string;
  name: string;
  kind: 'movie' | 'show';
  season?: number;
  episode?: number;
  /** The addon's own name, when the stream came from an addon. */
  provider?: string;
  /**
   * The addon's own link, for a video that plays through the addon (`link:…`). Each device follows it to the video, also when the
   * video's link has expired. It can hold the addon's settings, so it is never logged.
   */
  link?: string;
  /** The name of the video's file, when the addon says it. */
  fileName?: string;
}

export type Status = 'idle' | 'loading' | 'playing' | 'paused' | 'buffering' | 'ended' | 'error';

export interface PlaybackState {
  status: Status;
  file?: string;
  title?: string;
  folder?: string;
  position: number;
  duration: number;
  audio: number;
  subtitle: Subtitle;
  tracks: Tracks;
  /** Where a video that plays through an addon came from, so that another device can take it over. */
  source?: StreamSource;
  /** The name of another profile whose video plays. Its devices alone hear what it is, so the rest says that nothing plays. */
  busy?: string;
  /** The qualities to choose from. Left out where there is no choice. */
  quality?: Quality;
}

export interface Quality {
  /** Such as `1080p60`, best first. The LG TV has `Auto` before them, with which it chooses by itself. */
  names: string[];
  /** The one in use. */
  now: string;
}

/**
 * Someone who uses the TV. Each profile has its own history, libraries, keys and sign-ins there, and its own iPads and iPhones. Until a second
 * one is made, everything belongs to the first, and nothing asks about it.
 *
 * `welcome` and `profiles` have `profiles` (all of them), `profile` (this device's) and `group`: a key that only the devices of one profile
 * on one TV have, with which they recognise each other without the TV. A device without a profile gets neither of the last two. It gets
 * and sends nothing else until it sends `profile.set`, with the `id` of a profile, or a `name` for a new one. The TV answers with
 * `profile.done` and closes the connection, and the next `welcome` is the new profile's.
 */
export interface Profile {
  /** The first profile is `1`. */
  id: string;
  name: string;
  /** Such as `#5B8DEF`. */
  colour: string;
}

export interface Control {
  action: 'play' | 'pause' | 'seek' | 'audio' | 'subtitle' | 'next' | 'stop' | 'live' | 'quality';
  value?: number | string;
}

export interface PositionRecord {
  file: string;
  title: string;
  folder: string;
  position: number;
  duration: number;
  watched: boolean;
  /** Marked as watched by hand, so Trakt gets a play at `changed` even if it has an older one. */
  marked?: boolean;
  /** The next episode to watch after a Trakt play of the one before it. AirTV's own record of it is not a play. */
  next?: boolean;
  /** Milliseconds since 1970, on the clock of whoever sends it. */
  changed: number;
  device: string;
}

/** The next episode of a show, from Trakt's Up Next. */
export interface UpNextEpisode {
  /** The show's number in The Movie Database. */
  show: number;
  name: string;
  season: number;
  episode: number;
  /** When an episode of the show was last watched, in milliseconds since 1970. */
  time: number;
  /** The path of a wide picture, for a show that is not in the library. */
  backdrop?: string;
  /** For an episode that was not out yet when the list was read. */
  release?: Release;
}

/** When an episode comes out. Without either, nobody knows yet. */
export interface Release {
  /** Milliseconds since 1970. */
  time?: number;
  /** Such as 2027-01-05, when only the day is known. */
  day?: string;
}

/** Trakt's Up Next as an iPad or iPhone last read it. The newest reading wins. UpNext.swift has the same rules. */
export interface UpNextList {
  /** Left out until Trakt has answered once. */
  episodes?: UpNextEpisode[];
  /** Milliseconds since 1970. */
  read: number;
  /** Shows removed from Continue Watching, with the time their entry had. A later play brings the show back. */
  hidden: Record<string, number>;
}

/**
 * A title that was added to the local library by hand, or removed from it. A `local` message has `entries`, 400 at most. The iPad or iPhone
 * sends its whole list to its main TV when it connects, and the TV answers its `welcome` with the whole list of the TV. After that only
 * changes are sent, and the TV passes them on. For each title, whatever was done last counts. LocalLibrary.swift has the same rules.
 */
export interface LocalEntry {
  /** Such as `movie:603`, in The Movie Database. */
  id: string;
  /** When it was added or removed: milliseconds since 1970, on the clock of the iPad or iPhone, as with positions. */
  changed: number;
  /** Kept after removing a title, so that another device's copy does not bring it back. The rest is then left out. */
  removed?: boolean;
  name?: string;
  /** When it is not the same as the name. */
  originalName?: string;
  year?: number;
  genres?: string[];
  rating?: number;
  poster?: string;
  backdrop?: string;
  language?: string;
  /** Looked up a moment after a title was added. */
  themes?: string[];
}

export type ErrorCode =
  | 'version'
  | 'notPaired'
  | 'appClosed'
  | 'wrongCode'
  | 'codeExpired'
  | 'badMessage'
  /** The profile that was chosen is no longer on the TV, or there are too many. */
  | 'profile';

export type FailReason = 'format' | 'link' | 'gone' | 'noKey' | 'torbox' | 'appClosed' | 'noCache' | 'refused' | 'cancelled' | 'offline' | 'twitch'
  /** The addon's link no longer leads to a video. */
  | 'ended'
  /** The addon is still fetching the video. */
  | 'waiting'
  /** Another profile's video plays on the TV. The same `handoff` with `replaces` takes its place. */
  | 'busy'
  /** This device has not chosen a profile yet. */
  | 'noProfile';

export interface Envelope {
  v: number;
  type: string;
  id: string;
  body: any;
}

export const NO_TRACKS: Tracks = { audio: [], text: [] };

export const IDLE: PlaybackState = {
  status: 'idle',
  position: 0,
  duration: 0,
  audio: 0,
  subtitle: 'off',
  tracks: NO_TRACKS,
};

/** One movie, show or folder of other videos. The iPad or iPhone makes these, because it does the matching. */
export interface Title {
  /** Such as `movie:603`, in The Movie Database. Other IDs mean that there is no match. */
  id: string;
  kind: 'movie' | 'show' | 'folder';
  name: string;
  year?: number;
  genres?: string[];
  overview?: string;
  rating?: number;
  /** Paths of pictures at The Movie Database. */
  poster?: string;
  backdrop?: string;
  /** The language it was made in, such as `en`. */
  language?: string;
  /** What it is about, such as "time travel". */
  themes?: string[];
  /** Milliseconds since 1970. */
  added: number;
  /** The largest file comes first. */
  files: TitleFile[];
}

export interface TitleFile {
  file: string;
  title: string;
  /** The original file name. */
  name: string;
  /** Such as "4K, HDR, 24 GB". */
  detail: string;
  /** The folder it is in, for finding the next video. */
  folder: string;
  season?: number;
  episodes?: number[];
  srt?: FileRef[];
}

/** The accent and wallpaper of an iPad or iPhone. The newest one is used. */
export interface Appearance {
  /** Such as `#FFB020`. */
  accent: string;
  /** Text on the accent. */
  onAccent: string;
  /** A small frosted JPEG as Base64, or empty for the plain background. */
  picture: string;
  /** Whether a title's page continues its picture as a frosted background. */
  art: boolean;
  /** Milliseconds since 1970. */
  changed: number;
}

/** Which online services the TV shows. The newest choice is used, and without one there are none. */
export interface Online {
  /** The button that opens YouTube's own app. */
  youTube: boolean;
  /** The page for Twitch's live channels. An app from before 0.35 does not say. */
  twitch?: boolean;
  /** The number of the owner's own application at Twitch, for signing in on the TV. Left out when that device has none. */
  twitchClient?: string;
  /** Milliseconds since 1970. */
  changed: number;
}

/**
 * The Apple TV app speaks the same protocol, from the Swift code in `ios/AppleTV`. Its `welcome` also has `kind: 'appletv'`,
 * `app` (its own ID, for opening it) and `isEmpty` (it lost its positions, and needs them all again). Instead of `library` it gets
 * `matches`, because it arranges the library itself with the iPad's code, and `choices`, the languages to start with. An LG TV gets neither.
 */
export type TVKind = 'lg' | 'appletv';

/** The library is sent in parts, because one message can hold 1 MB. */
export interface LibraryPart {
  /** Changes when anything in the library changes. */
  version: string;
  part: number;
  parts: number;
  /** The key for The Movie Database, or empty. */
  movieKey: string;
  titles: Title[];
}

/**
 * An addon that was added or removed, in the `addons` message, which goes both ways between a TV and the devices of a profile: everything after
 * `welcome`, and then each change. For each addon, whatever was done last counts. A removed addon has only its `id`, a SHA-256 of the
 * address, because an address can hold a key. `AddonList.swift` has the same rules.
 */
export interface AddonEntry {
  id: string;
  /** Milliseconds since 1970, on the clock of the iPad or iPhone, as with positions. */
  changed: number;
  removed?: boolean;
  address?: string;
  name?: string;
}

/** One Stremio addon as the TV gets it. Its address is kept in the TV's database and never logged. */
export interface StremioAddon {
  address: string;
  /** The name from its manifest, or empty until it has answered. */
  name: string;
}

/** The debrid services that the streams can be filtered by. */
export type DebridService = 'torbox' | 'realdebrid';

/** One stream a Stremio addon offers for a title: a torrent, by its hash, or the addon's own link to the video. */
export interface StreamOffer {
  /** The addon's own name. */
  addon: string;
  /** What the addon calls the stream. */
  title: string;
  /** Such as "4K, HDR". */
  quality: string;
  seeders?: number;
  /** The release's languages, such as flags or "Multi Audio", capped by the app. */
  languages?: string[];
  /** Whether the addon says this stream has subtitles. */
  subtitles?: boolean;
  /** In bytes. */
  size?: number;
  /** The torrent's hash, in lowercase hex. Left out for a link. */
  hash?: string;
  /** The magnet link to give to TorBox. Left out for a link. */
  magnet?: string;
  /** The addon's own link to the video. Left out for a torrent. */
  link?: string;
  /** The debrid service it plays through, when that is known. AirTV gives every torrent to TorBox. */
  service?: DebridService;
  /** The addon says that its service still has to fetch the video. */
  waits?: boolean;
  /** The video file inside the torrent, when the addon says which one. */
  fileIndex?: number;
  fileName?: string;
}
