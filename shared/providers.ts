/**
 * Streaming services and broadcasters to look around in. The iPad app has the same list in Provider.swift.
 * Shows go by who first showed them. The Movie Database does not keep that for movies, so they go by where they stream now,
 * or by the provider's own film company.
 */
export interface Provider {
  id: string;
  name: string;
  /** The Movie Database's numbers for the channels. A line between numbers means any of them. */
  networks: string;
  /** The number of the service in the list of where to watch, which comes from JustWatch. */
  streaming?: string;
  /** Numbers of film companies. */
  companies?: string;
}

/** The country whose streaming lists are used. */
const COUNTRY = 'ZA';

export const PROVIDERS: Provider[] = [
  { id: 'netflix', name: 'Netflix', networks: '213', streaming: '8' },
  { id: 'prime', name: 'Prime Video', networks: '1024', streaming: '119|9' },
  { id: 'apple', name: 'Apple TV', networks: '2552', streaming: '350' },
  { id: 'disney', name: 'Disney+', networks: '2739', streaming: '337' },
  { id: 'bbc', name: 'BBC', networks: '4|332|3|100|1155', companies: '288' },
  { id: 'showmax', name: 'Showmax', networks: '2265' },
  { id: 'mnet', name: 'M-Net', networks: '192' },
  { id: 'hbo', name: 'HBO', networks: '49|3186', companies: '3268|7429' },
  { id: 'channel4', name: 'Channel 4', networks: '26', companies: '6705' },
  { id: 'itv', name: 'ITV', networks: '9|5871' },
  { id: 'paramount', name: 'Paramount+', networks: '4330' },
  { id: 'hulu', name: 'Hulu', networks: '453' },
  { id: 'peacock', name: 'Peacock', networks: '3353' },
  { id: 'crunchyroll', name: 'Crunchyroll', networks: '1112', streaming: '283' },
];

export const providerOf = (id?: string): Provider | undefined => PROVIDERS.find((provider) => provider.id === id);

export const hasMovies = ({ streaming, companies }: Provider): boolean => !!(streaming || companies);

/** What to ask The Movie Database for. */
export function providerItems({ networks, streaming, companies }: Provider, kind: 'movie' | 'show'): Record<string, string> {
  if (kind === 'show') return { with_networks: networks };
  if (streaming) return { with_watch_providers: streaming, watch_region: COUNTRY, with_watch_monetization_types: 'flatrate' };
  return companies ? { with_companies: companies } : {};
}

/** What the list holds, in one line. JustWatch has to be named wherever its data is used. */
export function providerNote({ name, streaming }: Provider, kind: 'movie' | 'show'): string {
  if (kind === 'show') return `Shows first released by ${name}`;
  return streaming ? `Movies on ${name} in South Africa, from JustWatch` : `Movies made with ${name}`;
}
