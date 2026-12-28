import type { UpNextEpisode, UpNextList } from '../../../shared/protocol';
import type { Store } from './store';

const NAME = 'upnext';
const MOST = 1000;

/** Trakt's Up Next, as an iPad or iPhone read it. The app has the same rules in UpNext.swift. */
export class UpNext {
  list: UpNextList;

  constructor(private store: Store, saved: Map<string, any>) {
    this.list = saved.get(NAME) ?? { read: 0, hidden: {} };
  }

  /** The episodes to show, without the ones removed by hand. Undefined when nothing is known. */
  get shown(): UpNextEpisode[] | undefined {
    return this.list.episodes?.filter(({ show, time }) => time > (this.list.hidden[show] ?? -1));
  }

  hide(show: number): boolean {
    const entry = this.list.episodes?.find((other) => other.show === show);
    return !!entry && this.merge({ read: 0, hidden: { [show]: entry.time } });
  }

  /** Takes in what a device knows. Returns whether anything changed. */
  merge(body: any): boolean {
    const before = JSON.stringify(this.list);
    let { episodes, read } = this.list;
    // A device whose clock is ahead must not keep later readings out.
    const given = Math.min(Number(body?.read) || 0, Date.now());
    if (given > read) {
      read = given;
      episodes = Array.isArray(body.episodes) ? body.episodes.filter(isEpisode).slice(0, MOST) : undefined;
    }
    const all = { ...this.list.hidden };
    for (const [show, time] of Object.entries(body?.hidden ?? {})) if (Number.isFinite(time)) all[show] = Math.max(all[show] ?? 0, Number(time));
    const hidden: Record<string, number> = {};
    for (const { show } of episodes ?? []) if (all[show] !== undefined) hidden[show] = all[show];
    this.list = { ...(episodes ? { episodes } : {}), read, hidden };
    if (JSON.stringify(this.list) === before) return false;
    void this.store.save(NAME, this.list);
    return true;
  }

  clear(): void {
    this.list = { read: 0, hidden: {} };
    void this.store.save(NAME, this.list);
  }
}

function isEpisode(entry: any): entry is UpNextEpisode {
  return !!entry && typeof entry.name === 'string' && [entry.show, entry.season, entry.episode].every(Number.isInteger) && Number.isFinite(entry.time);
}
