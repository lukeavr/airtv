import type { LibrarySource } from '../../../shared/internal';
import { localId } from '../../../shared/local';
import type { LocalEntry, Title } from '../../../shared/protocol';
import { call, SERVICE } from './luna';
import type { Titles } from './titles';

export { localId };

/** The local library on the TV: the titles that were added by hand, with their files when TorBox has them. */
export class LocalTitles {
  source: LibrarySource = 'local';
  version = 0;
  /** In name order. */
  list: Title[] = [];
  private entries = new Map<string, LocalEntry>();

  constructor(private titles: Titles) {}

  /** Fetches the list again when it has changed. */
  async refresh(version: number): Promise<void> {
    if (version === this.version) return;
    const entries: LocalEntry[] = [];
    for (;;) {
      const reply = await call(`${SERVICE}/local`, { from: entries.length });
      // Another change came meanwhile, and its own message will follow.
      if (!reply.returnValue || reply.version !== version) return;
      this.source = reply.source;
      entries.push(...reply.entries);
      if (!reply.entries.length || entries.length >= reply.total) break;
    }
    this.version = version;
    this.entries = new Map(entries.map((entry): [string, LocalEntry] => [entry.id, entry]));
    this.arrange();
  }

  has(id: string): boolean {
    return this.entries.has(localId(id) ?? '');
  }

  get(id: string): Title | undefined {
    return this.list.find((title) => title.id === id);
  }

  /** Shows a change at once. The service saves it, and answers with a new list. */
  keep(title: Title, isIn: boolean): void {
    const id = localId(title.id);
    if (!id) return;
    if (isIn) this.entries.set(id, { ...title, id, changed: Date.now() });
    else this.entries.delete(id);
    this.arrange();
    const { kind, name, year, genres, rating, poster, backdrop, language, themes } = title;
    void call(`${SERVICE}/keep`, { title: { id, kind, name, year, genres, rating, poster, backdrop, language, themes }, isIn });
  }

  /** Finds the files of each title. The apps have the same rules in LocalLibrary.swift. */
  arrange(): void {
    const known = new Map<string, Title>();
    for (const title of this.titles.list) {
      const id = title.kind !== 'folder' && localId(title.id);
      // A card with a year of its own holds other seasons, so the title's own card comes first.
      if (id && (!known.has(id) || title.id === id)) known.set(id, title);
    }
    this.list = Array.from(this.entries.values())
      .map(({ id, changed, name, year, genres, rating, poster, backdrop, language, themes }): Title => ({
        ...(known.get(id) ?? { id, kind: id.startsWith('show:') ? 'show' : 'movie', name: name ?? '', year, genres, rating, poster, backdrop, language, themes, files: [] }),
        added: changed,
      }))
      .sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }));
  }
}
