import { type FailReason, type Handoff, IDLE, type PlaybackState, type Status, type Subtitle } from '../../../shared/protocol';
import type { FoundSubtitle } from '../../../shared/internal';
import { AUTO, isLive } from '../../../shared/twitch';
import { AUTO_SUBTITLE, readWebSubtitle } from '../../../shared/subtitles';
import { call, SERVICE } from './luna';
import { type Cue, cueAt, parseSrt } from './srt';

const TICK = 100;
/** Time allowed for each way of loading a video. */
const LABELLED_LIMIT = 15000;
const PLAIN_LIMIT = 10000;
/** If the TV does not say that the video is ready, it is played anyway after this. */
const READY_LIMIT = 6000;
/** The TV counts as being in the right place within this many seconds. */
const NEAR = 5;
const STUCK_LIMIT = 15000;
/** The TV takes about this long to move after being told to play. Each start measures it again. */
const START_DELAY = 900;
const LONGEST_DELAY = 3000;
const DELAY_KEY = 'startDelay';
/** The quality that was chosen last for live channels. */
const QUALITY_KEY = 'twitchQuality';
/** A video can start a few seconds early and then jump to its place. That, and changing the audio track, is waited for without sound. */
const SETTLE_LIMIT = 2500;
const SETTLED = 0.8;
/** After a start, the difference with the iPad is measured during this time. */
const MEASURE_FROM = 1500;
const MEASURE_UNTIL = 4500;

type Way = 'labelled' | 'plain';
/** What the TV calls the list of qualities that a live channel gives. */
const LIST_TYPE = 'application/x-mpegURL';
/** A live channel that was paused for longer than this starts again at the live moment, because its old parts are gone. */
const LIVE_PAUSE = 20000;

export interface PlayerEvents {
  changed(): void;
  /** `loadTime` is how long the TV took to get ready, in seconds, without any waiting for the iPad. */
  started(position: number, loadTime: number): void;
  failed(reason: FailReason): void;
  ended(): void;
  cue(text: string): void;
  /** The search for English subtitles has ended. Undefined when it did not work. */
  searched(found: FoundSubtitle[] | undefined): void;
}

type VideoWithTracks = HTMLVideoElement & {
  mediaId?: string;
  audioTracks?: { length: number; [index: number]: { enabled: boolean } };
};

/** Plays one video at a time, from a set position. */
export class Player {
  job?: Handoff;
  status: Status = 'idle';
  audio = 0;
  subtitle: Subtitle = 'off';

  private video?: VideoWithTracks;
  private way: Way = 'labelled';
  private from = 0;
  private started = false;
  private reported = false;
  private renewed = false;
  private wantsPlay = true;
  private playCalled = false;
  private loadedAt = 0;
  private openedAt = 0;
  private loadTime = 0;
  private firstMoved = 0;
  private audioReady = false;
  /** Where the video should be at a moment, to match the iPad. */
  private meeting?: { position: number; time: number; begun: number; best: number };
  private startDelay = Number(localStorage.getItem(DELAY_KEY)) || START_DELAY;
  private lastTime = 0;
  private lastMoved = 0;
  private cues: Cue[] = [];
  /** The subtitle found online that was read last, before it is lined up. */
  private webCues?: { file: string; cues: Cue[] };
  private cueText = '';
  /** Changes with each new load, so that late answers for an old one are ignored. */
  private turn = 0;
  private pausedAt = 0;
  /** For live channels. One that a channel does not have counts as Auto. */
  private quality = localStorage.getItem(QUALITY_KEY) ?? AUTO;
  /** The TV could not play the chosen quality of this channel. */
  private refusesQuality = false;

  constructor(private holder: HTMLElement, private events: PlayerEvents) {
    setInterval(() => this.tick(), TICK);
  }

  // Commands

  open(job: Handoff): void {
    this.clear();
    this.job = job;
    this.audio = job.audio;
    this.subtitle = job.subtitle;
    this.from = Math.max(0, job.position);
    this.reported = false;
    this.renewed = false;
    this.refusesQuality = false;
    this.wantsPlay = true;
    this.openedAt = Date.now();
    this.load(this.isLive ? 'plain' : 'labelled');
  }

  /** A live channel has no position, no length and no skipping. */
  get isLive(): boolean {
    return isLive(this.job?.file);
  }

  /** Goes back to the live moment. */
  goLive(): void {
    if (!this.job || !this.isLive || this.status === 'loading') return;
    this.wantsPlay = true;
    void this.renewLive();
  }

  /** Starts the live channel again in this quality, and keeps it for the next one. */
  setQuality(name: string): void {
    if (!this.job || !this.isLive || (name !== AUTO && !this.job.qualities?.some((one) => one.name === name))) return;
    localStorage.setItem(QUALITY_KEY, name);
    if (name === this.qualityNow) return;
    this.quality = name;
    this.refusesQuality = false;
    this.wantsPlay = true;
    void this.renewLive();
  }

  /** The chosen quality, when this channel has it and the TV plays it. */
  private get chosen() {
    return this.refusesQuality ? undefined : this.job?.qualities?.find((one) => one.name === this.quality);
  }

  private get qualityNow(): string {
    return this.chosen?.name ?? AUTO;
  }

  stop(): void {
    this.clear();
    this.job = undefined;
    this.setStatus('idle');
  }

  play(): void {
    if (!this.video || this.wantsPlay) return;
    if (this.isLive && Date.now() - this.pausedAt > LIVE_PAUSE) return this.goLive();
    this.wantsPlay = true;
    this.lastMoved = Date.now();
    this.startVideo();
    if (this.started) this.setStatus('playing');
  }

  pause(): void {
    if (!this.video || !this.wantsPlay) return;
    this.wantsPlay = false;
    this.pausedAt = Date.now();
    this.meeting = undefined;
    this.video.pause();
    if (this.started) this.setStatus('paused');
  }

  toggle(): void {
    if (this.wantsPlay) this.pause();
    else this.play();
  }

  seek(position: number): void {
    if (this.isLive) return;
    const { duration } = this;
    const target = Math.max(0, duration ? Math.min(position, duration - 1) : position);
    if (!this.started || !this.video) {
      // Not playing yet, so the video is loaded again from the new place.
      if (this.job) this.open({ ...this.job, position: target, playAt: undefined, audio: this.audio, subtitle: this.subtitle });
      return;
    }
    this.meeting = undefined;
    this.lastMoved = Date.now();
    this.video.currentTime = target;
    this.showCue();
    this.events.changed();
  }

  setAudio(index: number): void {
    this.audio = index;
    if (this.started) void this.applyAudio();
    this.events.changed();
  }

  setSubtitle(subtitle: Subtitle): void {
    this.subtitle = subtitle;
    if (this.started) void this.applySubtitle();
    this.events.changed();
  }

  /** Leaves the video during its credits, which counts as having watched it. */
  endEarly(): void {
    if (this.started) this.setStatus('ended');
  }

  // State

  get position(): number {
    if (this.isLive) return 0;
    return this.started && this.video ? this.video.currentTime : this.from;
  }

  get duration(): number {
    if (this.isLive) return 0;
    const known = this.video?.duration;
    return known && Number.isFinite(known) ? known : this.job?.duration ?? 0;
  }

  get state(): PlaybackState {
    const { job } = this;
    if (!job) return IDLE;
    return {
      status: this.status,
      file: job.file,
      title: job.title,
      folder: job.folder,
      position: this.position,
      duration: this.duration,
      audio: this.audio,
      subtitle: this.subtitle,
      tracks: job.tracks,
      ...(job.source?.link ? { source: job.source } : {}),
      ...(job.qualities?.length ? { quality: { names: [AUTO, ...job.qualities.map(({ name }) => name)], now: this.qualityNow } } : {}),
    };
  }

  private setStatus(status: Status): void {
    if (this.status === status) return;
    this.status = status;
    this.events.changed();
  }

  // Loading

  private load(way: Way): void {
    const job = this.job!;
    this.removeVideo();
    this.way = way;
    this.started = false;
    this.playCalled = false;
    this.loadedAt = Date.now();
    this.lastTime = 0;
    this.firstMoved = 0;
    this.audioReady = false;
    this.meeting = undefined;
    const turn = ++this.turn;
    const video = document.createElement('video') as VideoWithTracks;
    this.video = video;
    const mine = (work: () => void) => () => {
      if (turn === this.turn) work();
    };
    video.preload = 'auto';
    video.muted = true;
    video.addEventListener('canplay', mine(() => this.startVideo()));
    video.addEventListener('error', mine(() => void this.recover('error')));
    video.addEventListener('ended', mine(() => this.finish()));
    video.addEventListener('waiting', mine(() => this.started && this.wantsPlay && this.setStatus('buffering')));
    video.addEventListener('playing', mine(() => this.started && this.setStatus('playing')));
    if (this.isLive) {
      // With Auto, the TV plays the whole list and chooses the quality itself. If it does not see what kind of file it is, the second way says so.
      const link = this.chosen?.link ?? job.link;
      if (way === 'plain') video.src = link;
      else {
        const source = document.createElement('source');
        source.setAttribute('src', link);
        source.setAttribute('type', LIST_TYPE);
        source.addEventListener('error', mine(() => void this.recover('error')));
        video.appendChild(source);
      }
    } else if (way === 'labelled') {
      // The TV refuses files labelled as MKV, but plays the same files labelled as MP4.
      const start = { option: { transmission: { playTime: { start: Math.round(this.from * 1000) } } } };
      const source = document.createElement('source');
      source.setAttribute('src', job.link);
      source.setAttribute('type', `video/mp4;mediaOption=${encodeURI(JSON.stringify(start))}`);
      source.addEventListener('error', mine(() => void this.recover('error')));
      video.appendChild(source);
    } else {
      video.addEventListener('loadedmetadata', mine(() => (video.currentTime = this.from)));
      video.src = job.link;
    }
    this.holder.appendChild(video);
    video.load();
    this.setStatus('loading');
    this.events.changed();
  }

  /** Plays once the video is ready, waiting for the iPad to reach the same place. */
  private startVideo(): void {
    const { video, turn } = this;
    if (!video || !this.wantsPlay) return;
    const wait = this.started ? 0 : (this.job?.playAt ?? 0) - this.startDelay - Date.now();
    if (this.playCalled && !this.started) return;
    this.playCalled = true;
    if (!this.started) this.loadTime = (Date.now() - this.openedAt) / 1000;
    const begin = () => {
      if (turn !== this.turn || !this.wantsPlay) return;
      this.lastMoved = Date.now();
      // A refusal here shows up as an error event or as a video that does not move.
      void video.play().catch(() => {});
    };
    if (wait > 0) {
      this.meeting = { position: this.from, time: this.job!.playAt!, begun: 0, best: -Infinity };
      setTimeout(begin, wait);
    } else begin();
  }

  /** Tries the next way of playing, after an error or when nothing is moving. */
  private async recover(cause: 'error' | 'slow'): Promise<void> {
    const job = this.job;
    if (!job) return;
    if (this.isLive) {
      if (!this.renewed) return this.renewLive();
      if (this.way === 'plain') return this.load('labelled');
      if (this.chosen) {
        this.refusesQuality = true;
        return this.load('plain');
      }
      return this.fail('format');
    }
    if (this.started) this.from = this.position || this.from;
    const wasPlaying = this.started;
    const turn = ++this.turn;
    if (!this.renewed) {
      const reply = await call(`${SERVICE}/renew`, { file: job.file, link: job.link });
      if (turn !== this.turn) return;
      if (reply.refused || reply.reason) {
        this.renewed = true;
        if (!reply.returnValue) return this.fail(reply.reason ?? 'link');
        this.job = { ...job, link: reply.link };
        return this.load('labelled');
      }
    }
    if (wasPlaying && cause === 'slow') return this.load('labelled');
    if (this.way === 'labelled') return this.load('plain');
    this.fail('format');
  }

  /** Asks Twitch for a new address and starts again at the live moment. */
  private async renewLive(): Promise<void> {
    const job = this.job!;
    const turn = ++this.turn;
    this.renewed = true;
    this.started = false;
    this.setStatus('loading');
    const reply = await call(`${SERVICE}/renew`, { file: job.file, link: job.link });
    if (turn !== this.turn) return;
    if (!reply.returnValue) return this.fail(reply.reason ?? 'twitch');
    this.job = { ...job, link: reply.link, qualities: reply.qualities };
    this.load('plain');
  }

  private fail(reason: FailReason): void {
    this.removeVideo();
    this.started = false;
    this.setStatus('error');
    this.events.failed(reason);
  }

  private finish(): void {
    if (!this.started) return;
    this.setStatus('ended');
    this.events.ended();
  }

  private tick(): void {
    const { video } = this;
    if (!video) return;
    const now = Date.now();
    const time = video.currentTime;
    const moved = time !== this.lastTime;
    if (this.started) {
      if (moved) this.lastMoved = now;
      this.lastTime = time;
      this.showCue();
      this.measure(time, now);
      const active = this.status === 'playing' || this.status === 'buffering';
      if (active && this.wantsPlay && now - this.lastMoved > STUCK_LIMIT) {
        this.lastMoved = now;
        void this.recover('slow');
      }
      return;
    }
    if (this.status !== 'loading') return;
    // The TV first reports 0, so only a time close to the one asked for counts.
    const near = this.isLive || Math.abs(time - this.from) <= NEAR;
    const holding = (this.job?.playAt ?? 0) > now;
    if (near && moved && this.lastTime > 0 && !video.paused && !holding) {
      if (!this.firstMoved) {
        this.firstMoved = now;
        const { turn } = this;
        void this.applyAudio().then(() => {
          if (turn === this.turn) this.audioReady = true;
        });
      }
      const { meeting } = this;
      const behind = meeting ? meeting.position + (now - meeting.time) / 1000 - time : 0;
      if ((this.audioReady && behind < SETTLED) || now - this.firstMoved > SETTLE_LIMIT) return this.begun(video);
    }
    this.lastTime = near ? time : 0;
    if (!this.playCalled && now - this.loadedAt > READY_LIMIT) this.startVideo();
    // Time spent waiting for the iPad does not count.
    const since = Math.max(this.loadedAt, this.playCalled ? Math.min(this.job?.playAt ?? 0, now) : 0);
    const limit = this.way === 'labelled' ? LABELLED_LIMIT : PLAIN_LIMIT;
    if (this.wantsPlay && now - since > limit) {
      this.loadedAt = now;
      void this.recover('slow');
    }
  }

  /** Learns how early to start, so that the next start matches the iPad more closely. */
  private measure(time: number, now: number): void {
    const { meeting } = this;
    if (!meeting) return;
    if (this.status !== 'playing') {
      this.meeting = undefined;
      return;
    }
    const since = now - meeting.begun;
    if (since < MEASURE_FROM) return;
    // The TV updates its position only a few times a second, so the furthest reading is the right one.
    meeting.best = Math.max(meeting.best, time - meeting.position - (now - meeting.time) / 1000);
    if (since < MEASURE_UNTIL) return;
    this.meeting = undefined;
    // A large difference has another cause, such as a slow connection.
    if (Math.abs(meeting.best) > 2) return;
    this.startDelay = Math.round(Math.max(0, Math.min(LONGEST_DELAY, this.startDelay - meeting.best * 1000)));
    localStorage.setItem(DELAY_KEY, String(this.startDelay));
  }

  private begun(video: HTMLVideoElement): void {
    this.started = true;
    video.muted = false;
    if (this.meeting) this.meeting.begun = Date.now();
    this.lastMoved = Date.now();
    // Only the first start waits for the iPad. Later loads are repairs.
    if (this.job) this.job = { ...this.job, playAt: undefined };
    this.setStatus('playing');
    void this.applySubtitle();
    if (!this.reported) {
      this.reported = true;
      this.events.started(this.position, this.loadTime);
    }
    // A working link can be refused again much later, for example after a long pause.
    const { turn } = this;
    setTimeout(() => {
      if (turn === this.turn) this.renewed = false;
    }, 60000);
  }

  // Tracks

  private async applyAudio(): Promise<void> {
    const { video, audio } = this;
    const tracks = video?.audioTracks;
    if (tracks && audio < tracks.length) {
      for (let i = 0; i < tracks.length; i += 1) {
        if (tracks[i].enabled !== (i === audio)) tracks[i].enabled = i === audio;
      }
    } else if (audio > 0 && video?.mediaId) {
      await call('luna://com.webos.media/selectTrack', { mediaId: video.mediaId, type: 'audio', index: audio });
    }
  }

  private async applySubtitle(): Promise<void> {
    const { video, subtitle, turn } = this;
    this.cues = [];
    this.showCue();
    if (subtitle === AUTO_SUBTITLE) void this.findSubtitles();
    const embedded = /^text:(\d+)$/.exec(subtitle);
    const mediaId = video?.mediaId;
    if (mediaId) await call('luna://com.webos.media/setSubtitleEnable', { mediaId, enable: !!embedded });
    if (embedded && mediaId && turn === this.turn) {
      await call('luna://com.webos.media/selectTrack', { mediaId, type: 'text', index: Number(embedded[1]) });
    }
    if (subtitle.startsWith('srt:')) {
      const reply = await call(`${SERVICE}/subtitles`, { file: subtitle.slice(4) });
      if (subtitle === this.subtitle && reply.returnValue) this.cues = parseSrt(reply.text);
    }
    const web = readWebSubtitle(subtitle);
    if (web && subtitle === this.subtitle) {
      if (this.webCues?.file !== web.file) {
        const reply = await call(`${SERVICE}/subtitles`, { file: subtitle });
        if (subtitle !== this.subtitle) return;
        if (!reply.returnValue) {
          this.setSubtitle('off');
          return this.events.searched(undefined);
        }
        this.webCues = { file: web.file, cues: parseSrt(reply.text) };
      }
      this.cues = this.webCues!.cues.map((cue) => ({ ...cue, start: cue.start * web.speed + web.shift, end: cue.end * web.speed + web.shift }));
    }
  }

  /** Looks for English subtitles online and switches the best one on. */
  private async findSubtitles(): Promise<void> {
    const job = this.job;
    if (!job) return;
    const reply = await call(`${SERVICE}/findSubtitles`, { file: job.file, link: job.link, folder: job.folder, duration: this.duration });
    // Something else was chosen, or another video opened, in the meantime.
    if (this.job?.file !== job.file || this.subtitle !== AUTO_SUBTITLE) return;
    const found: FoundSubtitle[] | undefined = reply.returnValue ? reply.found : undefined;
    this.setSubtitle(found?.[0]?.subtitle ?? 'off');
    this.events.searched(found);
  }

  private showCue(): void {
    const text = this.video ? cueAt(this.cues, this.video.currentTime) : '';
    if (text === this.cueText) return;
    this.cueText = text;
    this.events.cue(text);
  }

  // Tidying up

  private clear(): void {
    this.turn += 1;
    this.removeVideo();
    this.started = false;
    this.cues = [];
    this.showCue();
  }

  /** Lets go of the video fully, because the TV can only decode one at a time. */
  private removeVideo(): void {
    const { video } = this;
    if (!video) return;
    this.video = undefined;
    this.turn += 1;
    video.pause();
    while (video.firstChild) video.removeChild(video.firstChild);
    video.removeAttribute('src');
    video.load();
    video.remove();
  }
}
