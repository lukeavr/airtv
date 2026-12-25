/** Keeps the last 200 events in memory. Callers must never pass titles, links, keys or addresses. */
const events: string[] = [];

export function log(event: string): void {
  events.push(`${new Date().toISOString()} ${event}`);
  if (events.length > 200) events.shift();
}

export const recentEvents = (): string[] => events.slice();

/** A short, safe description of an error: its code, never its message, which can hold a link. */
export function errorName(error: unknown): string {
  const { code, name } = (error ?? {}) as { code?: unknown; name?: unknown };
  return String(code ?? name ?? 'unknown');
}
