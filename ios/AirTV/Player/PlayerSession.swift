import SwiftUI

/// One visit to the player: opens a video, chooses its tracks, saves the position and finds the next one.
@MainActor
@Observable
final class PlayerSession: Identifiable {
    enum Phase: Equatable {
        case opening, playing, ended
        case failed(String)
    }

    private(set) var video: Video
    private(set) var phase = Phase.opening
    /// Waiting for more of the video for longer than half a second.
    private(set) var isWaiting = false
    private(set) var isSlow = false
    /// A separate SRT file that has been switched on.
    private(set) var subtitleFile: Library.Subtitle?

    /// The intro, recap or credits playing now, when it can be skipped.
    private(set) var skippable: SkipPart?

    @ObservationIgnored private var skipParts: [SkipPart] = []
    /// The video whose times have been asked for.
    @ObservationIgnored private var skipsAsked: FileID?
    @ObservationIgnored private let app = AppModel.shared
    @ObservationIgnored private let player = PlayerModel.shared
    @ObservationIgnored private var openedAt = Date.now
    @ObservationIgnored private var linkTime = 0.0
    @ObservationIgnored private var resumeAt = 0.0
    @ObservationIgnored private var savedAt = Date.now
    @ObservationIgnored private var waitingSince: Date?
    @ObservationIgnored private var tracksChosen = false
    @ObservationIgnored private var renewedAt: Date?
    @ObservationIgnored private var isRecovering = false
    @ObservationIgnored private let nowPlaying = NowPlaying()
    @ObservationIgnored private var openedFileAfter: Double?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var hasLeft = false
    @ObservationIgnored private let startsPaused: Bool
    @ObservationIgnored private var viewing: Viewing
    /// The player still says that the video has ended for a moment after going back from the end.
    @ObservationIgnored private var isLeavingEnd = false
    @ObservationIgnored private(set) var isClosed = false
    @ObservationIgnored private var leaving: Task<Void, Never>?

    private static let saveEvery: TimeInterval = 5
    private static let slowAfter: TimeInterval = 20

    /// `paused` opens the video and waits, so that something else can start it at the right moment.
    init(_ video: Video, from position: Double, paused: Bool = false) {
        self.video = video
        resumeAt = position
        startsPaused = paused
        viewing = Self.viewing(video)
    }

    private static func viewing(_ video: Video) -> Viewing {
        Viewing(isWatched: TitleStore.shared.catalogue.isWatched(video, AppModel.shared.positions))
    }

    var next: Video? { TitleStore.shared.following(video, limit: 1).first }
    var nextKind: SkipPart.Next { TitleStore.shared.next(after: video) }
    var subtitleFiles: [Library.Subtitle] { app.library.subtitles(for: video) }
    /// Where the video is, or will be once it has opened.
    var position: Double { phase == .opening ? resumeAt : player.state.position }
    var duration: Double { player.state.duration }
    var isPlaying: Bool { phase == .playing && player.isPlaying }

    // MARK: Opening and closing

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        TraktStore.shared.opened(self)
        open(at: resumeAt, paused: startsPaused)
        nowPlaying.start(.init(
            play: { [weak self] in if self?.player.state.paused == true { self?.togglePause() } },
            pause: { [weak self] in if self?.player.state.paused == false { self?.togglePause() } },
            skip: { [weak self] in self?.seek(to: (self?.position ?? 0) + $0) },
            seek: { [weak self] in self?.seek(to: $0) }
        ))
        player.pictureInPicture.skipped = { [weak self] in self?.seek(to: (self?.position ?? 0) + $0) }
        player.pictureInPicture.closed = { [weak self] in
            if self?.player.state.paused == false { self?.togglePause() }
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func close() {
        isClosed = true
        save()
        logResult()
        work?.cancel()
        watcher?.cancel()
        nowPlaying.stop()
        player.pictureInPicture.stop()
        player.stop(isLast: true)
        UIApplication.shared.isIdleTimerDisabled = false
        TraktStore.shared.closed(self)
    }

    func tryAgain() { open(at: position) }

    /// Plays the next video, or another file of the same episode.
    func playNext(_ version: Video? = nil) {
        guard let next = version ?? next else { return }
        save()
        logResult()
        video = next
        TraktStore.shared.sync(after: 1)
        subtitleFile = nil
        viewing = Self.viewing(next)
        open(at: app.positions.start(of: next.id))
    }

    /// Goes to the end of the part that plays now, or to the next video when nothing comes after it.
    func skip(_ part: SkipPart) {
        guard phase == .playing else { return }
        guard part.leads(to: nextKind) else { return seek(to: part.end) }
        // Credits can start before the part of the video from which it counts as watched.
        viewing.finish()
        app.save(video, position: position, duration: duration, watched: true)
        playNext()
    }

    private func open(at position: Double, renew: Bool = false, paused: Bool = false) {
        work?.cancel()
        resumeAt = position
        phase = .opening
        isRecovering = false
        tracksChosen = false
        waitingSince = .now
        openedAt = .now
        openedFileAfter = nil
        player.stop()
        let video = video
        work = Task {
            do {
                let link = try await app.link(to: video.id, renew: renew)
                guard !Task.isCancelled else { return }
                linkTime = Date.now.timeIntervalSince(openedAt)
                let tracks = app.folderTracks[video.folder]
                var subtitles = app.settings.subtitleLanguage
                switch tracks?.subtitles {
                case .off: subtitles = ""
                case .track(let track): subtitles = track.language
                case nil: break
                }
                player.load(PlayerRequest(
                    link: link, position: position, audioLanguages: tracks?.audio?.language ?? app.settings.audioLanguage,
                    subtitleLanguages: subtitles, paused: paused
                ))
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription, code: (error as? TorBoxError)?.code ?? "link")
            }
        }
    }

    // MARK: Controls

    func togglePause() {
        if player.state.paused {
            player.play()
        } else {
            player.pause()
            save()
        }
    }

    func seek(to position: Double) {
        guard phase == .playing || phase == .ended else { return }
        // Stopping a second early means that Play next still appears.
        player.seek(to: min(max(0, position), max(0, duration - 1)))
        if phase == .ended {
            phase = .playing
            isLeavingEnd = true
            player.play()
        }
        savedAt = .distantPast
        jumps += 1
    }

    func leftApp() {
        hasLeft = true
        save()
        let small = player.pictureInPicture!
        guard !small.isActive else { return }
        let opensSmall = phase == .playing && small.opensOnLeaving
        guard opensSmall else { return player.pause() }
        leaving = Task {
            // The small window can open a moment after the app has left the screen. When the device was locked, it does not open.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, !small.isActive { player.pause() }
        }
    }

    func returned() {
        leaving?.cancel()
        if hasLeft { player.refresh() }
        hasLeft = false
        player.pictureInPicture.stop()
    }

    func openSmallWindow() { player.pictureInPicture.start() }

    // MARK: Moving to the TV

    /// Goes up with every skip, so that a handoff under way can follow.
    private(set) var jumps = 0
    /// The TV has taken over.
    private(set) var isOnTV = false

    func plan() throws -> HandoffPlan {
        let track = { (track: PlayerTrack) in
            HandoffPlan.Track(codec: track.codec, language: track.language, name: track.title, selected: track.selected)
        }
        let picture = player.state.tracks.first { $0.kind == .video && $0.selected } ?? player.state.tracks.first { $0.kind == .video }
        return try HandoffPlan(picture: picture?.codec ?? "", audio: audioTracks.map(track), subtitles: subtitleTracks.map(track))
    }

    /// `lead` is how far ahead of this device the TV should start, in seconds. Returns nil when there is nothing to hand over.
    func handoff(_ plan: HandoffPlan, lead: Double) async throws -> Message.Handoff? {
        let video = video
        let link = try await app.link(to: video.id)
        guard self.video == video, phase == .playing else { return nil }
        let track = { (track: PlayerTrack) in Message.Track(language: track.language, name: track.title, format: track.format) }
        let place = player.livePosition + lead
        guard place < duration - 1 else { return nil }
        let titles = TitleStore.shared
        return Message.Handoff(
            file: video.id.description, link: link, title: titles.name(of: video), folder: video.folderName, position: place, duration: duration,
            audio: plan.audio, subtitle: subtitleFile.map { "srt:\($0.id)" } ?? plan.subtitle.map { "text:\($0)" } ?? "off",
            srt: subtitleFiles.map { Message.FileRef(file: $0.id.description, title: $0.name) },
            next: titles.following(video).map { Message.FileRef(file: $0.id.description, title: titles.name(of: $0)) },
            tracks: Message.Tracks(audio: audioTracks.map(track), text: subtitleTracks.filter { !$0.isImage }.map(track)),
            deviceName: UIDevice.current.name
        )
    }

    func movedToTV() {
        player.pause()
        save()
        isOnTV = true
    }

    // MARK: Tracks

    var audioTracks: [PlayerTrack] { player.state.tracks.filter { $0.kind == .audio } }
    /// Tracks inside the video. Separate files are listed on their own.
    var subtitleTracks: [PlayerTrack] { player.state.tracks.filter { $0.kind == .sub && !$0.isExternal } }

    func chooseAudio(_ track: PlayerTrack) {
        player.select(.audio, number: track.number)
        app.remember(in: video.folder) { $0.audio = track.memory }
    }

    func chooseSubtitles(_ track: PlayerTrack?) {
        player.select(.sub, number: track?.number)
        subtitleFile = nil
        app.remember(in: video.folder) { $0.subtitles = track.map { FolderTracks.Subtitles.track($0.memory) } ?? .off }
    }

    func chooseSubtitles(_ file: Library.Subtitle) {
        subtitleFile = file
        let video = video
        Task {
            do {
                let link = try await app.link(to: file.id)
                guard self.video == video, subtitleFile == file else { return }
                player.addSubtitle(link, title: file.name)
            } catch {
                if subtitleFile == file { subtitleFile = nil }
                log("Subtitle file: failed, \((error as? TorBoxError)?.code ?? "link")")
            }
        }
    }

    /// The languages were given when the video was opened. This also matches the names, once they are known.
    private func chooseRememberedTracks() {
        let tracks = app.folderTracks[video.folder]
        if let wanted = tracks?.audio { choose(wanted, from: audioTracks, .audio) }
        if case .track(let wanted) = tracks?.subtitles { choose(wanted, from: subtitleTracks, .sub) }
    }

    private func choose(_ wanted: TrackMemory, from tracks: [PlayerTrack], _ kind: PlayerTrack.Kind) {
        guard let index = TrackChoice.match(wanted, in: tracks.map(\.memory)), !tracks[index].selected else { return }
        player.select(kind, number: tracks[index].number)
    }

    // MARK: Watching over the video

    private func check() {
        let state = player.state
        if !isRecovering { follow(state) }
        showWaiting(state)
        followSkips(state)
        if phase == .playing || phase == .ended, state.duration > 0 {
            nowPlaying.update(
                video, position: state.position, duration: state.duration, isPlaying: player.isPlaying && !state.buffering
            )
        }
    }

    private func followSkips(_ state: PlayerSnapshot) {
        if phase == .playing, state.duration > 0, skipsAsked != video.id {
            (skipsAsked, skipParts) = (video.id, [])
            Task { [video] in
                let parts = await SkipTimes.shared.parts(of: video, duration: state.duration)
                if self.video == video { skipParts = parts }
            }
        }
        let part = phase == .playing && skipsAsked == video.id ? SkipPart.current(skipParts, at: state.position) : nil
        let shown = part?.label(before: nextKind) == nil ? nil : part
        if skippable != shown { skippable = shown }
    }

    private func follow(_ state: PlayerSnapshot) {
        if state.loaded, !tracksChosen {
            tracksChosen = true
            openedFileAfter = Date.now.timeIntervalSince(openedAt)
            chooseRememberedTracks()
        }
        if phase == .opening, state.startTime != nil {
            phase = .playing
            savedAt = .now
            log("Started in \(seconds(Date.now.timeIntervalSince(openedAt))), link \(seconds(linkTime)), file open at \(seconds(openedFileAfter ?? 0)), from \(resumeAt > 0 ? "a saved place" : "the start")")
            log("Opening steps after the link: \(state.steps.joined(separator: ", "))")
        }
        if phase == .opening || phase == .playing, state.failure != nil { return recover() }
        if !state.ended { isLeavingEnd = false }
        if phase == .playing, !isLeavingEnd { viewing.moved(to: state.position, duration: state.duration) }
        if phase == .playing, state.ended, !isLeavingEnd {
            // A video that stops well before its end has lost its connection.
            if state.duration > 0, state.position < state.duration - 15 { recover() } else { finish() }
        }
        if phase == .playing, !state.paused, Date.now.timeIntervalSince(savedAt) >= Self.saveEvery { save() }
    }

    private func showWaiting(_ state: PlayerSnapshot) {
        let waits = phase == .opening || (phase == .playing && state.buffering)
        if !waits { waitingSince = nil } else if waitingSince == nil { waitingSince = .now }
        let waited = waitingSince.map { Date.now.timeIntervalSince($0) } ?? 0
        if isWaiting != (waited > 0.5) { isWaiting = waited > 0.5 }
        if isSlow != (waited > Self.slowAfter) { isSlow = waited > Self.slowAfter }
    }

    private func finish() {
        phase = .ended
        app.save(video, position: duration, duration: duration, watched: true)
        logResult()
    }

    /// A refused link is replaced once. Anything else is shown.
    private func recover() {
        let place = phase == .opening ? resumeAt : player.state.position
        let paused = player.state.paused
        let failure = player.state.failure ?? "stopped early"
        phase = .opening
        resumeAt = place
        isRecovering = true
        work?.cancel()
        work = Task {
            let recently = renewedAt.map { Date.now.timeIntervalSince($0) < 60 } ?? false
            if !recently, let link = try? await app.link(to: video.id), await TorBox.isRefused(link) {
                guard !Task.isCancelled else { return }
                log("Link refused, asking for a new one")
                renewedAt = .now
                return open(at: place, renew: true, paused: paused)
            }
            guard !Task.isCancelled else { return }
            fail("This video could not be played.", code: failure)
        }
    }

    private func fail(_ text: String, code: String) {
        player.stop()
        isRecovering = false
        phase = .failed(text)
        log("Playing failed: \(code)")
    }

    func save() {
        savedAt = .now
        guard phase == .playing, player.state.startTime != nil, duration > 0 else { return }
        resumeAt = player.state.position
        guard !viewing.keepsRecord(at: resumeAt, duration: duration) else { return }
        app.save(video, position: resumeAt, duration: duration, watched: viewing.isWatched)
    }

    private func logResult() {
        let state = player.state
        guard state.startTime != nil else { return }
        let tracks = state.tracks.map { "\($0.kind.rawValue) \($0.codec)\($0.selected ? " (on)" : "")" }.joined(separator: ", ")
        log("Played: \(state.height) lines, decoder \(state.decoder), asked for again \(state.chipReturns) times, \(tracks)")
        log("Stalled \(seconds(state.stalled)), of which \(seconds(state.waited)) waiting for the network. "
            + "Skips: \(state.seeks), \(seconds(state.seeks > 0 ? state.seekTime / Double(state.seeks) : 0)) each. "
            + "Speed \(Int(state.speed)) Mbit/s, \(Int(state.ahead)) s ready")
    }

    private func log(_ text: String) { EventLog.shared.add(text) }
}

extension PlayerTrack {
    var memory: TrackMemory { TrackMemory(language: language, name: title) }

    private static let formats = [
        "aac": "AAC", "ac3": "AC-3", "eac3": "E-AC-3", "dts": "DTS", "truehd": "TrueHD", "flac": "FLAC", "opus": "Opus", "mp3": "MP3",
        "subrip": "SRT", "ass": "ASS", "mov_text": "Text", "webvtt": "WebVTT", "hdmv_pgs_subtitle": "PGS", "dvd_subtitle": "DVD",
    ]

    var format: String { Self.formats[codec] ?? codec.uppercased() }

    var menuName: String {
        let language = TrackChoice.name(of: language)
        let parts = [language, title.isEmpty ? nil : title, format].compactMap { $0 }
        return language == nil && title.isEmpty ? "Track \(number), \(format)" : parts.joined(separator: ", ")
    }
}
