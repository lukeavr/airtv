import type { Card, Watched } from '../../../shared/internal';
import type { PositionRecord } from '../../../shared/protocol';
import type { Extras, Store, StoredPosition } from './store';

const LIMIT = 500;
const CARDS = 20;
const prefix = 'position:';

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

  continueWatching(): Card[] {
    return this.newest()
      .filter((record) => !record.watched && record.position >= 60)
      .slice(0, CARDS)
      .map(({ file, title, folder, position, duration }) => ({ file, title, folder, position, duration }));
  }

  /** Everything known, for the marks in the library. */
  all(): Record<string, Watched> {
    const all: Record<string, Watched> = {};
    this.records.forEach(({ position, duration, watched, changed }, file) => (all[file] = { position, duration, watched, changed }));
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
