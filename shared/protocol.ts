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

/** `off`, `text:<place among text tracks>` or `srt:<file ID>`. */
export type Subtitle = string;

export interface Handoff {
  /** Permanent ID, such as `torrent:123:4`. */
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
}

export interface Control {
  action: 'play' | 'pause' | 'seek' | 'audio' | 'subtitle' | 'next' | 'stop';
  value?: number | string;
}

export interface PositionRecord {
  file: string;
  title: string;
  folder: string;
  position: number;
  duration: number;
  watched: boolean;
  /** Milliseconds since 1970, on the clock of whoever sends it. */
  changed: number;
  device: string;
}

export type ErrorCode =
  | 'version'
  | 'notPaired'
  | 'appClosed'
  | 'wrongCode'
  | 'codeExpired'
  | 'badMessage';

export type FailReason = 'format' | 'link' | 'gone' | 'noKey' | 'torbox' | 'appClosed';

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
