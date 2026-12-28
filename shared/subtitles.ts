/** Asks the TV to find English subtitles for this video. */
export const AUTO_SUBTITLE = 'web:auto';

/** An English subtitle found online, and how it is lined up with the video. */
export interface WebSubtitle {
  /** The number of its file at the service. */
  file: string;
  /** Seconds added to every line, after its time is multiplied by `speed`. */
  shift: number;
  speed: number;
}

/** Such as `web:1951976249:-1280:1.042709`: the file, the shift in milliseconds and the speed. */
export const webSubtitle = ({ file, shift, speed }: WebSubtitle): string => `web:${file}:${Math.round(shift * 1000)}:${Number(speed.toFixed(6))}`;

export function readWebSubtitle(text: string): WebSubtitle | undefined {
  const [, file, shift, speed] = /^web:(\d{1,15}):(-?\d{1,7}):(\d(?:\.\d{1,6})?)$/.exec(text) ?? [];
  return file && Number(speed) > 0 ? { file, shift: Number(shift) / 1000, speed: Number(speed) } : undefined;
}

/** Moves subtitles found online earlier or later. Anything else stays as it is. */
export function moveSubtitle(text: string, seconds: number): string {
  const found = readWebSubtitle(text);
  return found ? webSubtitle({ ...found, shift: found.shift + seconds }) : text;
}
