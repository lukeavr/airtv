/** The ID that a title has in the local library. A year after the number only tells two cards of one title apart. */
export function localId(id: unknown): string | undefined {
  return /^((?:movie|show):\d{1,9})(?:@\d+)?$/.exec(String(id))?.[1];
}
