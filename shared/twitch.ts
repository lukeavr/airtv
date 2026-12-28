/** Live channels on Twitch. Their file ID is `twitch:<channel>`. The iPad has the same rules in Twitch.swift. */

const FILE = /^twitch:([a-z0-9_]{1,25})$/;

/** The channel that a file ID stands for, or nothing for every other kind of video. */
export function twitchChannel(file: string | undefined): string | undefined {
  return FILE.exec(file ?? '')?.[1];
}

export const isLive = (file: string | undefined) => twitchChannel(file) !== undefined;
