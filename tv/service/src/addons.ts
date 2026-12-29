import type { AddonEntry, StremioAddon } from '../../../shared/protocol';
import { sha256 } from './certificate';
import type { Settings } from './store';
import { normalizeAddon } from './stremio';

/** The time of an addon from before addons were shared. Lists that differ are joined, and any later removal counts. */
const BEFORE = 1;
/** Clocks are matched when devices connect, but never to the millisecond. */
const SAME_TIME = 5000;
const KEEP_REMOVED = 365 * 24 * 60 * 60 * 1000;
/** More than anybody has. It keeps a faulty device from filling the memory. */
const MOST = 500;
const LONGEST = 20000;

/** Leaves out what does not belong in an entry. */
function clean(given: any): AddonEntry | undefined {
  if (!/^[0-9a-f]{64}$/.test(String(given?.id ?? '')) || typeof given.changed !== 'number' || !Number.isFinite(given.changed)) return undefined;
  const { id, changed, address } = given;
  if (given.removed === true || address === undefined) return { id, changed, removed: true };
  if (typeof address !== 'string' || address.length > LONGEST || !normalizeAddon(address) || sha256(address) !== id) return undefined;
  return { id, changed, address, name: String(given.name ?? '').slice(0, 80) };
}

/**
 * The addons that this TV and the devices of one profile share: for each addon, whatever was done last counts. The apps have the same rules
 * in AddonList.swift. The addresses can hold keys, so they are never logged, and a removed addon keeps only a hash of its address.
 *
 * The addons are in the profile's settings, as they always were, with the times beside them. Nothing here sends or saves anything: each
 * change returns what was new, for the hub to pass on.
 */
export class Addons {
  constructor(private settings: Settings) {}

  private get times(): Record<string, { changed: number; removed?: boolean }> {
    return (this.settings.addonTimes = this.settings.addonTimes ?? {});
  }

  private find(id: string): StremioAddon | undefined {
    return (this.settings.stremio ?? []).find(({ address }) => sha256(address) === id);
  }

  /** Also the addons that were removed, for the devices. */
  get all(): AddonEntry[] {
    const { times } = this;
    const shown = (this.settings.stremio ?? []).map(({ address, name }): AddonEntry => {
      const id = sha256(address);
      return { id, changed: times[id]?.changed ?? BEFORE, address, name };
    });
    const removed = Object.keys(times)
      .filter((id) => times[id].removed && Date.now() - times[id].changed < KEEP_REMOVED)
      .map((id): AddonEntry => ({ id, changed: times[id].changed, removed: true }));
    return shown.concat(removed);
  }

  /** Takes in what a device knows, with its times on the clock of this TV. */
  merge(given: unknown[]): AddonEntry[] {
    return given.map(clean).filter((entry): entry is AddonEntry => !!entry && this.put(entry));
  }

  /** An app from before addons were shared sends its whole list. It cannot say what was removed, so its addons are only added. */
  mergeOld(given: any[]): AddonEntry[] {
    return this.merge(given
      .filter((addon) => typeof addon?.address === 'string' && !this.times[sha256(addon.address)] && !this.find(sha256(addon.address)))
      .map(({ address, name }) => ({ id: sha256(address), changed: BEFORE, address, name })));
  }

  /** Adds an addon, gives it another name, or removes it without a name. */
  set(address: string, name?: string): AddonEntry[] {
    const id = sha256(address);
    const old = this.find(id);
    if (name === undefined ? !old : old?.name === name) return [];
    // A clock that was put back must not keep the newest action out.
    const changed = Math.max(Date.now(), (this.times[id]?.changed ?? 0) + 1);
    const entry: AddonEntry = name === undefined ? { id, changed, removed: true } : { id, changed, address, name };
    this.keep(entry);
    return [entry];
  }

  clear(): void {
    this.settings.stremio = [];
    delete this.settings.addonTimes;
  }

  /** Returns whether the entry was new. */
  private put(entry: AddonEntry): boolean {
    const old = this.find(entry.id);
    const time = this.times[entry.id] ?? (old && { changed: BEFORE });
    if (time) {
      if (entry.changed <= time.changed) return false;
      const isSame = !!old === !entry.removed && (!old || !entry.name || old.name === entry.name);
      if (isSame && entry.changed <= time.changed + SAME_TIME) return false;
    } else if (this.all.length >= MOST) return false;
    this.keep(entry);
    return true;
  }

  private keep({ id, changed, removed, address, name }: AddonEntry): void {
    const { settings } = this;
    this.times[id] = removed ? { changed, removed } : { changed };
    const old = this.find(id);
    if (removed) settings.stremio = settings.stremio.filter((addon) => addon !== old);
    else if (old) old.name = name || old.name;
    else settings.stremio = (settings.stremio ?? []).concat({ address: address!, name: name ?? '' });
  }
}
