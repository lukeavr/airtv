/** Live channels on Twitch. Their file ID is `twitch:<channel>`. The iPad has the same rules in Twitch.swift. */

import type { LiveChannel } from './internal';
import type { LiveQuality } from './protocol';

const FILE = /^twitch:([a-z0-9_]{1,25})$/;

/** The channel that a file ID stands for, or nothing for every other kind of video. */
export function twitchChannel(file: string | undefined): string | undefined {
  return FILE.exec(file ?? '')?.[1];
}

/** Reads what was typed: a channel's name, or a link to it such as `twitch.tv/name`. */
export function readChannel(text: string): string | undefined {
  const name = text.trim().toLowerCase().replace(/^.*twitch\.tv\//, '').replace(/[/?#].*$/, '').replace(/^@/, '');
  return twitchChannel(`twitch:${name}`);
}

/** Reads Twitch's answer about the followed channels. */
export function liveChannels(reply: any): LiveChannel[] {
  return (Array.isArray(reply?.data) ? reply.data : []).filter((one: any) => twitchChannel(`twitch:${one?.user_login}`)).map((one: any) => ({
    channel: one.user_login,
    name: String(one.user_name || one.user_login),
    title: String(one.title ?? ''),
    game: String(one.game_name ?? ''),
    viewers: Number(one.viewer_count) || 0,
    picture: /^https:\/\//.test(one.thumbnail_url) ? one.thumbnail_url.replace('{width}', '440').replace('{height}', '248') : '',
  }));
}

/** 950, 1.2K or 34K. */
export const shortCount = (count: number) => (count < 1000 ? String(count) : `${count < 10000 ? Math.floor(count / 100) / 10 : Math.floor(count / 1000)}K`);

export const isLive = (file: string | undefined) => twitchChannel(file) !== undefined;

/** The TV chooses the quality by itself, by its connection. */
export const AUTO = 'Auto';

/** The qualities in a channel's list, best first, with the sound alone last. */
export function twitchQualities(list: string): LiveQuality[] {
  const found: (LiveQuality & { bandwidth: number })[] = [];
  let fields: string | undefined;
  for (const line of list.split(/\r?\n/)) {
    if (line.startsWith('#EXT-X-STREAM-INF:')) fields = line;
    else if (line && !line.startsWith('#') && fields) {
      const height = /[:,]RESOLUTION=\d+x(\d+)/.exec(fields)?.[1];
      const rate = Math.round(Number(/[:,]FRAME-RATE=([\d.]+)/.exec(fields)?.[1] ?? 0));
      const name = height ? `${height}p${rate > 30 ? rate : ''}` : 'Audio only';
      const bandwidth = height ? Number(/[:,]BANDWIDTH=(\d+)/.exec(fields)?.[1] ?? 0) : -1;
      // Two sizes can have the same name, and the first one is the channel's own.
      if (!found.some((other) => other.name === name)) found.push({ name, link: line, bandwidth });
      fields = undefined;
    }
  }
  return found.sort((a, b) => b.bandwidth - a.bandwidth).map(({ name, link }) => ({ name, link }));
}
