import type { Control, FileRef, FailReason, Handoff, PlaybackState } from './protocol';

/** What the background service tells the TV app, over the `events` subscription. */
export type AppEvent =
  | { event: 'snapshot'; tvName: string; cards: Card[]; hasKey: boolean; library: string }
  | { event: 'pairing'; code: string | null }
  | { event: 'handoff'; handoff: Handoff }
  | { event: 'control'; control: Control };

/** One Continue Watching card. */
export interface Card extends FileRef {
  folder: string;
  position: number;
  duration: number;
}

/** How far a file has been watched. */
export interface Watched {
  position: number;
  duration: number;
  watched: boolean;
  changed: number;
}

/** What The Movie Database adds to a title's page. */
export interface About {
  minutes?: number;
  certificate?: string;
  cast: string[];
  /** The episodes of the season asked for. */
  episodes: { number: number; name: string; overview: string; still?: string; minutes?: number }[];
}

/** What the TV app tells the background service. */
export interface AppReport {
  visible: boolean;
  state: PlaybackState;
  started?: { file: string; position: number; loadTime: number };
  failed?: { file: string; reason: FailReason };
}
