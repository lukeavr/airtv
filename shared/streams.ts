/** How streams from Stremio addons are shown, shared by the TV and the service. The iPad has the same rules in StremioRules.swift. */

/** How many languages of one stream are shown beside the peers, before the rest are counted. */
export const SHOWN_LANGUAGES = 3;

/** The languages as the list shows them: the first few, then how many were left out. */
export function languageLine(languages: readonly string[] | undefined): string {
  if (!languages?.length) return '';
  const shown = languages.slice(0, SHOWN_LANGUAGES).join(' ');
  return languages.length > SHOWN_LANGUAGES ? `${shown} +${languages.length - SHOWN_LANGUAGES}` : shown;
}
