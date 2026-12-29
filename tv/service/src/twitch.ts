import { randomInt } from 'crypto';
import type { FailReason, LiveQuality } from '../../../shared/protocol';
import { twitchQualities } from '../../../shared/twitch';
import { fetch } from './fetch';

/**
 * Asks Twitch where a live channel can be played, the way its own website does for somebody who is not signed in.
 * Twitch does not document this, so it can stop working. Twitch.swift does the same on the iPad and the Apple TV.
 */
const CLIENT = 'kimne78kx3ncx6brgo4mv6wki5h1ko';
const QUERY = 'ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9';
const AGENT = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';
const MOST = 1024 * 1024;

export class TwitchError extends Error {
  constructor(readonly reason: FailReason, readonly code: string) {
    super(code);
    this.name = 'TwitchError';
  }
}

export class Twitch {
  /** `stand` replaces both of Twitch's servers in the tests. */
  constructor(private stand?: string) {}

  /** The address of a channel's list of qualities, and what is in it. They work for a limited time, so every start asks for new ones. */
  async stream(channel: string): Promise<{ link: string; qualities: LiveQuality[] }> {
    const { value, signature } = await this.pass(channel);
    const query = new URLSearchParams({
      platform: 'web',
      p: String(randomInt(0, 1000000)),
      allow_source: 'true',
      allow_audio_only: 'true',
      playlist_include_framerate: 'true',
      multigroup_video: 'true',
      supported_codecs: 'h264',
      fast_bread: 'true',
      sig: signature,
      token: value,
    });
    const address = `${this.stand ?? 'https://usher.ttvnw.net'}/api/v2/channel/hls/${channel}.m3u8?${query}`;
    const { status, body } = await this.ask(address);
    if (status === 404) throw new TwitchError('offline', 'OFFLINE');
    if (status !== 200 || !body.toString('utf8', 0, 7).startsWith('#EXTM3U')) throw new TwitchError('twitch', `STREAM_${status}`);
    return { link: address, qualities: twitchQualities(body.toString('utf8')) };
  }

  private async pass(channel: string): Promise<{ value: string; signature: string }> {
    const body = JSON.stringify({
      operationName: 'PlaybackAccessToken',
      extensions: { persistedQuery: { version: 1, sha256Hash: QUERY } },
      variables: { isLive: true, login: channel, isVod: false, vodID: '', playerType: 'embed', platform: 'site' },
    });
    const reply = await this.ask(`${this.stand ?? 'https://gql.twitch.tv'}/gql`, { method: 'POST', body });
    let data: any;
    try {
      data = JSON.parse(reply.body.toString('utf8'))?.data;
    } catch {
      // Not an answer from Twitch's own service.
    }
    if (reply.status !== 200 || !data) throw new TwitchError('twitch', `PASS_${reply.status}`);
    const pass = data.streamPlaybackAccessToken;
    // Twitch answers without a pass when there is no such channel.
    if (!pass) throw new TwitchError('offline', 'NO_CHANNEL');
    if (typeof pass.value !== 'string' || typeof pass.signature !== 'string') throw new TwitchError('twitch', 'BAD_PASS');
    return pass;
  }

  private async ask(address: string, send: { method?: string; body?: string } = {}) {
    try {
      return await fetch(address, MOST, { 'Client-ID': CLIENT, 'User-Agent': AGENT, ...(send.body ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(send.body) } : {}) }, send);
    } catch {
      throw new TwitchError('twitch', 'NO_ANSWER');
    }
  }
}
