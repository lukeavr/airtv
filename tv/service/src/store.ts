import type { PositionRecord, StreamSource, Tracks, FileRef } from '../../../shared/protocol';
import { errorName, log } from './log';

export interface Device {
  id: string;
  name: string;
  /** SHA-256 of the pairing secret, so the database does not hold the secret itself. */
  secretHash: string;
}

export interface Config {
  tvId: string;
  tvName: string;
  key: string;
  cert: string;
  devices: Device[];
  torboxKey: string;
  /** The Stremio addons the iPad or iPhone added. Kept here so that the TV works without it. */
  stremio: { address: string; name: string }[];
  /** Where videos that were added from Stremio came from, by their file ID. */
  sources?: Record<string, StreamSource>;
}

/** What the TV needs to start a recent video without the iPad. */
export interface Extras {
  audio: number;
  subtitle: string;
  tracks: Tracks;
  srt: FileRef[];
  next: FileRef[];
}

export interface StoredPosition extends PositionRecord {
  /** When this TV received or made the change, on its own clock. */
  received: number;
  extras?: Extras;
}

/** Named JSON values that survive a restart. */
export interface Store {
  /** `memory` means that nothing will survive a restart. */
  readonly kind: string;
  load(): Promise<Map<string, any>>;
  save(name: string, value: unknown): Promise<void>;
  remove(name: string): Promise<void>;
}

export type Call = (method: string, params: object) => Promise<any>;

const KIND = 'app.airtv.tv.service:1';
/** Rows can hold a part of the library, so a few at a time keeps each reply small. */
const PAGE = 50;

/** Uses the TV's own database, DB8. */
export class DatabaseStore implements Store {
  kind = 'database';
  private ids = new Map<string, string>();
  private queue: Promise<void> = Promise.resolve();

  constructor(private call: Call) {}

  async load(): Promise<Map<string, any>> {
    const values = new Map<string, any>();
    try {
      await this.call('putKind', {
        id: KIND,
        owner: 'app.airtv.tv.service',
        private: true,
        indexes: [{ name: 'name', props: [{ name: 'name' }] }],
      });
      let page: string | undefined;
      do {
        const reply = await this.call('find', { query: { from: KIND, limit: PAGE, ...(page ? { page } : {}) } });
        for (const row of reply.results ?? []) {
          this.ids.set(row.name, row._id);
          values.set(row.name, JSON.parse(row.value));
        }
        page = reply.next;
      } while (page);
    } catch (error) {
      log(`Database not available: ${errorName(error)}`);
      this.kind = 'memory';
    }
    return values;
  }

  save(name: string, value: unknown): Promise<void> {
    return this.enqueue(async () => {
      const text = JSON.stringify(value);
      const id = this.ids.get(name);
      if (id) {
        await this.call('merge', { objects: [{ _id: id, value: text }] });
      } else {
        const reply = await this.call('put', { objects: [{ _kind: KIND, name, value: text }] });
        this.ids.set(name, reply.results[0].id);
      }
    });
  }

  remove(name: string): Promise<void> {
    return this.enqueue(async () => {
      const id = this.ids.get(name);
      if (!id) return;
      this.ids.delete(name);
      await this.call('del', { ids: [id], purge: true });
    });
  }

  /** One write at a time, so that a quick second save finds the ID made by the first. */
  private enqueue(work: () => Promise<void>): Promise<void> {
    if (this.kind === 'memory') return Promise.resolve();
    this.queue = this.queue.then(work).catch((error) => log(`Saving failed: ${errorName(error)}`));
    return this.queue;
  }
}
