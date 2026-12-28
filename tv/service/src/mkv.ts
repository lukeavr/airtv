import { fetch } from './fetch';

// Reads when a video's own subtitles appear, and the names of its chapters, from an MKV without reading the video.
// The iPad app has the same rules for subtitles in SubtitleIndex.swift. Its player reads the chapters.

const HEAD = 256 * 1024;
const LARGEST_INDEX = 16 * 1024 * 1024;
const LARGEST_CHAPTERS = 1024 * 1024;
/** Tracks with fewer lines hold only signs or forced lines. */
const FEWEST_LINES = 20;
const MOST_TRACKS = 3;

const ID = {
  segment: 0x18538067, seekHead: 0x114d9b74, seek: 0x4dbb, seekId: 0x53ab, seekPosition: 0x53ac, info: 0x1549a966, scale: 0x2ad7b1,
  tracks: 0x1654ae6b, track: 0xae, number: 0xd7, type: 0x83, language: 0x22b59c, languageTag: 0x22b59d,
  cues: 0x1c53bb6b, cue: 0xbb, time: 0xb3, places: 0xb7, cueTrack: 0xf7, cluster: 0x1f43b675, ebml: 0x1a45dfa3,
  chapters: 0x1043a770, edition: 0x45b9, isDefault: 0x45db, isOrdered: 0x45dd, chapter: 0xb6, chapterStart: 0x91, isHidden: 0x98, display: 0x80, name: 0x85,
};
const SUBTITLE = 0x11;

type Read = (from: number, length: number) => Promise<Buffer>;

interface Element {
  id: number;
  start: number;
  end: number;
}

/** One element's name and where its content is. Undefined when it is not whole. */
function element(data: Buffer, at: number): Element | undefined {
  const number = (from: number, keepsMarker: boolean): { value: number; length: number } | undefined => {
    const first = data[from];
    if (!first) return undefined;
    const length = Math.clz32(first) - 23;
    if (from + length > data.length) return undefined;
    let value = keepsMarker ? first : first & (0xff >> length);
    for (let i = 1; i < length; i += 1) value = value * 256 + data[from + i];
    return { value, length };
  };
  const id = number(at, true);
  const size = id && number(at + id.length, false);
  if (!id || !size) return undefined;
  const start = at + id.length + size.length;
  return { id: id.value, start, end: start + size.value };
}

/** The elements inside a part of the data. The last one can end after it. */
function inside(data: Buffer, start: number, end: number): Element[] {
  const all: Element[] = [];
  for (let at = start; at < Math.min(end, data.length); ) {
    const next = element(data, at);
    if (!next) break;
    all.push(next);
    at = next.end;
  }
  return all;
}

function whole(data: Buffer, { start, end }: Element): number {
  let value = 0;
  for (let i = start; i < Math.min(end, data.length); i += 1) value = value * 256 + data[i];
  return value;
}

/** The start times of each subtitle track, in seconds. English tracks come first, then those with the most lines. */
export async function readTimes(read: Read): Promise<number[][]> {
  const head = await read(0, HEAD);
  const first = element(head, 0);
  if (!first || first.id !== ID.ebml) return [];
  const segment = element(head, first.end);
  if (!segment || segment.id !== ID.segment) return [];
  let scale = 1000000;
  let index: number | undefined;
  const tracks = new Map<number, { isEnglish: boolean; times: number[] }>();
  for (const part of inside(head, segment.start, head.length)) {
    if (part.id === ID.cluster) break;
    const children = inside(head, part.start, part.end);
    if (part.id === ID.seekHead) {
      for (const seek of children.filter(({ id }) => id === ID.seek)) {
        const values = inside(head, seek.start, seek.end);
        const [id, position] = [ID.seekId, ID.seekPosition].map((wanted) => values.find((value) => value.id === wanted));
        if (id && position && whole(head, id) === ID.cues) index = segment.start + whole(head, position);
      }
    } else if (part.id === ID.info) {
      const found = children.find(({ id }) => id === ID.scale);
      if (found) scale = whole(head, found);
    } else if (part.id === ID.tracks) {
      for (const track of children.filter(({ id }) => id === ID.track)) {
        const values = inside(head, track.start, track.end);
        const value = (wanted: number) => values.find(({ id }) => id === wanted);
        const [number, type] = [value(ID.number), value(ID.type)];
        if (!number || !type || whole(head, type) !== SUBTITLE) continue;
        const language = value(ID.languageTag) ?? value(ID.language);
        // English is what a track without a language has.
        const code = language ? head.toString('latin1', language.start, language.end) : 'eng';
        tracks.set(whole(head, number), { isEnglish: /^en/i.test(code), times: [] });
      }
    }
  }
  if (index === undefined || !tracks.size) return [];
  const start = await read(index, 16);
  const cues = element(start, 0);
  if (!cues || cues.id !== ID.cues || cues.end - cues.start > LARGEST_INDEX) return [];
  const data = await read(index + cues.start, cues.end - cues.start);
  for (const cue of inside(data, 0, data.length)) {
    if (cue.id !== ID.cue) continue;
    const values = inside(data, cue.start, cue.end);
    const time = values.find(({ id }) => id === ID.time);
    if (!time) continue;
    for (const place of values.filter(({ id }) => id === ID.places)) {
      const track = inside(data, place.start, place.end).find(({ id }) => id === ID.cueTrack);
      if (track) tracks.get(whole(data, track))?.times.push((whole(data, time) * scale) / 1e9);
    }
  }
  return Array.from(tracks.values())
    .filter(({ times }) => times.length >= FEWEST_LINES)
    .sort((a, b) => Number(b.isEnglish) - Number(a.isEnglish) || b.times.length - a.times.length)
    .slice(0, MOST_TRACKS)
    .map(({ times }) => times.sort((a, b) => a - b));
}

/** A named place in a video. */
export interface Chapter {
  /** Seconds. */
  start: number;
  title: string;
}

/** The chapters of an MKV, in the order of the file. Empty when it has none. */
export async function readChapters(read: Read): Promise<Chapter[]> {
  const head = await read(0, HEAD);
  const first = element(head, 0);
  if (!first || first.id !== ID.ebml) return [];
  const segment = element(head, first.end);
  if (!segment || segment.id !== ID.segment) return [];
  let place: number | undefined;
  for (const part of inside(head, segment.start, head.length)) {
    if (part.id === ID.cluster) break;
    if (part.id === ID.chapters && part.end <= head.length) return chaptersIn(head, part);
    if (part.id !== ID.seekHead) continue;
    for (const seek of inside(head, part.start, part.end).filter(({ id }) => id === ID.seek)) {
      const values = inside(head, seek.start, seek.end);
      const [id, position] = [ID.seekId, ID.seekPosition].map((wanted) => values.find((value) => value.id === wanted));
      if (id && position && whole(head, id) === ID.chapters) place = segment.start + whole(head, position);
    }
  }
  if (place === undefined) return [];
  const start = await read(place, 16);
  const chapters = element(start, 0);
  if (!chapters || chapters.id !== ID.chapters || chapters.end > LARGEST_CHAPTERS) return [];
  const data = await read(place, chapters.end);
  return chaptersIn(data, chapters);
}

function chaptersIn(data: Buffer, all: Element): Chapter[] {
  const isOn = (values: Element[], wanted: number) => values.some((value) => value.id === wanted && whole(data, value) === 1);
  // An ordered edition plays pieces in its own order, so its times are not those of the file.
  const editions = inside(data, all.start, all.end)
    .filter(({ id }) => id === ID.edition)
    .map(({ start, end }) => inside(data, start, end))
    .filter((values) => !isOn(values, ID.isOrdered));
  const edition = editions.find((values) => isOn(values, ID.isDefault)) ?? editions[0] ?? [];
  const chapters: Chapter[] = [];
  for (const { id, start, end } of edition) {
    if (id !== ID.chapter) continue;
    const values = inside(data, start, end);
    const time = values.find((value) => value.id === ID.chapterStart);
    if (!time || isOn(values, ID.isHidden)) continue;
    const display = values.find((value) => value.id === ID.display);
    const name = display && inside(data, display.start, display.end).find((value) => value.id === ID.name);
    chapters.push({ start: whole(data, time) / 1e9, title: name ? data.toString('utf8', name.start, name.end) : '' });
  }
  return chapters;
}

/** Reads parts of the video behind a link. */
const reader = (link: string): Read => async (from, length) => {
  const { status, body } = await fetch(link, length, { Range: `bytes=${from}-${from + length - 1}` });
  // A server that ignores the range would send the whole video from its start.
  if (status !== 206 && !(status === 200 && from === 0)) throw Object.assign(new Error('range'), { code: `STATUS_${status}` });
  return body;
};

/** The same, for the video behind a link. */
export const subtitleTimes = (link: string): Promise<number[][]> => readTimes(reader(link));
export const chapters = (link: string): Promise<Chapter[]> => readChapters(reader(link));
