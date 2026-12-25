export interface Cue {
  start: number;
  end: number;
  text: string;
}

const TIME = /(\d+):(\d\d):(\d\d)[,.](\d{1,3})\s*-->\s*(\d+):(\d\d):(\d\d)[,.](\d{1,3})/;

const toSeconds = (h: string, m: string, s: string, ms: string): number =>
  Number(h) * 3600 + Number(m) * 60 + Number(s) + Number(ms.padEnd(3, '0')) / 1000;

/** Reads an SRT file. Broken entries are left out, and formatting tags are removed. */
export function parseSrt(text: string): Cue[] {
  const cues: Cue[] = [];
  for (const block of text.replace(/\r\n?/g, '\n').split(/\n[ \t]*\n/)) {
    const lines = block.split('\n');
    const at = lines.findIndex((line) => TIME.test(line));
    if (at < 0) continue;
    const [, h1, m1, s1, f1, h2, m2, s2, f2] = TIME.exec(lines[at])!;
    const words = lines
      .slice(at + 1)
      .join('\n')
      .replace(/<[^>]*>|\{\\[^}]*\}/g, '')
      .trim();
    if (words) cues.push({ start: toSeconds(h1, m1, s1, f1), end: toSeconds(h2, m2, s2, f2), text: words });
  }
  return cues.sort((a, b) => a.start - b.start);
}

export function cueAt(cues: Cue[], time: number): string {
  return cues
    .filter((cue) => cue.start <= time && time < cue.end)
    .map((cue) => cue.text)
    .join('\n');
}
