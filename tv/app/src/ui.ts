/** Small helpers for drawing screens and moving the focus with the remote. */

export type Child = Node | string | false | null | undefined;

export function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className = '',
  ...children: Child[]
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  for (const child of children) if (child) node.append(child);
  return node;
}

export function button(className: string, press: () => void, ...children: Child[]): HTMLButtonElement {
  const node = el('button', className, ...children);
  node.addEventListener('click', press);
  return node;
}

const PATHS = {
  audio: '<path d="M5 9.5v5M9 6.5v11M13 9v6M17 5v14M21 10v4" transform="translate(-1 0)"/>',
  subtitles: '<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M7 14.5h5M15 14.5h2M7 11h2M12 11h5"/>',
  skiptimes: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  pause: '<g fill="currentColor" stroke="none"><rect x="6" y="4.5" width="4" height="15" rx="1.3"/><rect x="14" y="4.5" width="4" height="15" rx="1.3"/></g>',
  live: '<circle cx="12" cy="12" r="2.6" fill="currentColor"/><path d="M7.8 16.2a6 6 0 0 1 0-8.4M16.2 7.8a6 6 0 0 1 0 8.4M5 19a10 10 0 0 1 0-14M19 5a10 10 0 0 1 0 14"/>',
  play: '<path fill="currentColor" d="M7 4.8v14.4L19 12z"/>',
};

export function icon(name: keyof typeof PATHS): HTMLElement {
  const node = el('span', 'icon');
  node.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${PATHS[name]}</svg>`;
  return node;
}

/** 1:05:09 or 5:09. */
export function clock(seconds: number): string {
  const whole = Math.max(0, Math.floor(seconds));
  const [h, m, s] = [Math.floor(whole / 3600), Math.floor(whole / 60) % 60, whole % 60];
  const two = (value: number) => String(value).padStart(2, '0');
  return h ? `${h}:${two(m)}:${two(s)}` : `${m}:${two(s)}`;
}

export function timeLeft(seconds: number): string {
  const minutes = Math.max(1, Math.round(seconds / 60));
  const h = Math.floor(minutes / 60);
  return h ? `${h} h ${String(minutes % 60).padStart(2, '0')} min left` : `${minutes} min left`;
}

export type Direction = 'left' | 'right' | 'up' | 'down';

/** Moves the focus to the nearest button in a direction. */
export function moveFocus(area: HTMLElement, direction: Direction): void {
  const all = Array.from(area.querySelectorAll<HTMLElement>('button'));
  const from = document.activeElement as HTMLElement | null;
  if (!from || !all.includes(from)) {
    all[0]?.focus();
    return;
  }
  const a = from.getBoundingClientRect();
  const across = direction === 'left' || direction === 'right';
  const sign = direction === 'left' || direction === 'up' ? -1 : 1;
  let best: HTMLElement | undefined;
  let bestScore = Infinity;
  for (const node of all) {
    if (node === from) continue;
    const b = node.getBoundingClientRect();
    const dx = b.left + b.width / 2 - (a.left + a.width / 2);
    const dy = b.top + b.height / 2 - (a.top + a.height / 2);
    const ahead = (across ? dx : dy) * sign;
    const aside = Math.abs(across ? dy : dx);
    if (ahead <= 1 || (across && aside > a.height)) continue;
    const score = ahead + aside * 2;
    if (score < bestScore) [best, bestScore] = [node, score];
  }
  best?.focus();
  best?.scrollIntoView({ block: 'nearest', inline: 'nearest' });
}
