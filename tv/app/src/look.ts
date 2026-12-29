import type { Appearance } from '../../../shared/protocol';

/** The width of the smallest copy of a title's picture. Stretched over the screen, it looks frosted without the TV having to blur anything. */
const SMALL = 14;

let showsArt = true;

/** Takes over the accent and the wallpaper of an iPad or iPhone. A profile without one has AirTV's own. */
export function showLook(look?: Appearance): void {
  const { style, classList } = document.documentElement;
  if (!look) {
    for (const name of ['--accent', '--on-accent', '--accent-deep', '--wallpaper']) style.removeProperty(name);
    classList.remove('frosted');
    showsArt = true;
    return;
  }
  const { accent, onAccent, picture, art } = look;
  style.setProperty('--accent', accent);
  style.setProperty('--on-accent', onAccent);
  style.setProperty('--accent-deep', darker(accent));
  style.setProperty('--wallpaper', picture ? `url("data:image/jpeg;base64,${picture}")` : 'none');
  classList.toggle('frosted', picture !== '');
  showsArt = art;
}

/** For a line on a light button. */
function darker(colour: string): string {
  const parts = [1, 3, 5].map((start) => Math.round(parseInt(colour.slice(start, start + 2), 16) * 0.72));
  return `rgb(${parts.join(', ')})`;
}

/** The last few pictures, so that a page that is drawn again does not flash. */
const made = new Map<string, HTMLCanvasElement>();

/** A title's own picture, frosted and darkened, for behind its page. */
export function frostedArt(address: string): HTMLElement | false {
  if (!showsArt) return false;
  const ready = made.get(address);
  if (ready) return ready;
  const canvas = document.createElement('canvas');
  canvas.className = 'art';
  canvas.width = 96;
  canvas.height = 54;
  made.set(address, canvas);
  if (made.size > 6) made.delete(made.keys().next().value!);
  const image = new Image();
  image.onload = () => {
    const small = document.createElement('canvas');
    small.width = SMALL;
    small.height = Math.round((SMALL * 9) / 16);
    const [first, second] = [small.getContext('2d'), canvas.getContext('2d')];
    if (!first || !second) return;
    for (const context of [first, second]) context.imageSmoothingQuality = 'high';
    first.drawImage(image, 0, 0, small.width, small.height);
    second.drawImage(small, 0, 0, canvas.width, canvas.height);
    // White text has to stay readable on the brightest picture.
    second.fillStyle = 'rgba(14, 15, 18, .68)';
    second.fillRect(0, 0, canvas.width, canvas.height);
    canvas.classList.add('ready');
  };
  // Without its frosted picture, a page is only plain.
  image.onerror = () => made.delete(address);
  image.src = address;
  return canvas;
}
