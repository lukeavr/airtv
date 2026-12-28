import type { Card, Watched } from '../../../shared/internal';
import type { PositionRecord } from '../../../shared/protocol';
import type { Extras, Store, StoredPosition } from './store';

/** Marking whole shows adds many at once. */
const LIMIT = 3000;
const CARDS = 20;
const prefix = 'position:';

const WATCHED = 0.9;
/** Seconds of a watched video that can be played again before it counts as started. */
const REPLAY_LIMIT = 60;
/** A larger step is a skip. */
const LONGEST_STEP = 5;

/** Decides whether a video counts as watched while it plays. The iPad app has the same rules in Viewing.swift. */
export class Viewing {
  private replayed = 0;
  private last?: number;

  constructor(public watched: boolean) {}

  moved(position: number, duration: number): void {
    const step = this.last === undefined ? 0 : position - this.last;
    this.last = position;
    if (!(duration > 0)) return;
    if (position / duration >= WATCHED) {
      this.watched = true;
      this.replayed = 0;
    } else if (this.watched && step > 0 && step <= LONGEST_STEP) {
      this.replayed += step;
      if (this.replayed > REPLAY_LIMIT) {
        this.watched = false;
        this.replayed = 0;
      }
    }
  }

  /** While a watched video is only looked at again, its record stays as it is. */
  keepsRecord(position: number, duration: number): boolean {
    return this.watched && duration > 0 && position / duration < WATCHED;
  }
}

/** Watch positions. The newest change to each file wins, whichever device made it. */
export class Positions {
  private records = new Map<string, StoredPosition>();

  constructor(private store: Store, saved: Map<string, any>) {
    saved.forEach((value, name) => {
      if (name.startsWith(prefix)) this.records.set(value.file, value);
    });
  }

  get(file: string): StoredPosition | undefined {
    return this.records.get(file);
  }

  /** Returns whether the record was newer than the one already held. */
  put(record: PositionRecord, extras?: Extras): boolean {
    const old = this.records.get(record.file);
    if (old && old.changed >= record.changed) return false;
    const stored: StoredPosition = { ...record, received: Date.now(), extras: extras ?? old?.extras };
    this.records.set(record.file, stored);
    void this.store.save(prefix + record.file, stored);
    this.trim();
    return true;
  }

  receivedSince(time: number): PositionRecord[] {
    // A time in the future means that the TV's clock has gone back, so everything is sent.
    const since = time > Date.now() ? 0 : time;
    return this.newest()
      .filter((record) => record.received > since)
      .map(({ received, extras, ...record }) => record);
  }

  /** `knowsNext` is whether Trakt's Up Next says which episodes come next. */
  continueWatching(knowsNext = false): Card[] {
    return this.newest()
      .filter((record) => !record.watched && (record.position >= 60 || (record.next && !knowsNext)))
      .slice(0, CARDS)
      .map(({ file, title, folder, position, duration, changed, next }) => ({ file, title, folder, position, duration, changed, next: knowsNext ? undefined : next }));
  }

  /** Everything known, for the marks in the library. */
  all(): Record<string, Watched> {
    const all: Record<string, Watched> = {};
    this.records.forEach(({ position, duration, watched, changed, next }, file) => (all[file] = { position, duration, watched, changed, next }));
    return all;
  }

  private newest(): StoredPosition[] {
    return Array.from(this.records.values()).sort((a, b) => b.changed - a.changed);
  }

  private trim(): void {
    if (this.records.size <= LIMIT) return;
    for (const record of this.newest().slice(LIMIT)) {
      this.records.delete(record.file);
      void this.store.remove(prefix + record.file);
    }
  }
}
