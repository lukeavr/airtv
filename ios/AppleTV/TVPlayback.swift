import SwiftUI

/// Plays videos on this Apple TV, chosen here or handed over by an iPad or iPhone, and tells the paired devices what plays.
@MainActor
@Observable
final class TVPlayback {
    static let shared = TVPlayback()

    /// The video on the screen. The player's screen is open while there is one.
    private(set) var session: PlayerSession?
    /// The live channel on the screen, instead of a video.
    private(set) var live: LiveSession?
    /// Something is on the screen.
    var isOpen: Bool { session != nil || live != nil }
    /// Opened, and waiting for the moment to start.
    private(set) var isStarting = false
    /// The device that this video came from.
    private(set) var origin: String?

    static let idle = Message.State(status: "idle", position: 0, duration: 0, audio: 0, subtitle: "off", tracks: .init())
    @ObservationIgnored private(set) var state = TVPlayback.idle

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var told = Date.distantPast
    @ObservationIgnored private var endedAt: Date?
    @ObservationIgnored private var isMatching = false
    @ObservationIgnored private let player = PlayerModel.shared

    /// About how long a paused video takes to make sound again. The iPad uses the same.
    private static let resumeTime = 0.1
    private static let tellEvery = 1.0
    /// Without a next video, the player closes this many seconds after the end.
    private static let closesAfter = 5.0
    /// How long the end screen waits for an answer.
    private static let asksFor = 5 * 60.0

    // MARK: Starting

    /// Plays a video that was chosen here.
    func play(_ video: Video, from position: Double? = nil) {
        origin = nil
        begin(PlayerSession(video, from: position ?? AppModel.shared.positions.start(of: video.id), paused: true)) { true }
    }

    /// Carries on with a video from an iPad or iPhone, from the moment it gets there.
    func open(_ handoff: Message.Handoff) {
        if let channel = TwitchChannel(file: handoff.file) { return open(channel, from: handoff.deviceName) }
        guard let id = FileID(handoff.file) else { return TVModel.shared.failed(.init(file: handoff.file, reason: "gone")) }
        let app = AppModel.shared
        app.take(link: handoff.link, for: id)
        if let source = handoff.source { StremioStore.shared.take(source, for: id) }
        let known = app.library.videos[id]
        // A video that was added a moment ago is not in the library here yet.
        let video = known ?? Video(
            id: id, title: handoff.title, fileName: handoff.title, size: 0, added: .now, folder: handoff.folder, folderName: handoff.folder
        )
        if known == nil { Task { await app.refreshNow() } }
        origin = handoff.deviceName
        let asked = Date.now
        begin(PlayerSession(video, from: handoff.position, paused: true, tracks: Self.tracks(of: handoff, id))) { [weak self] in
            guard let self else { return false }
            let loadTime = Date.now.timeIntervalSince(asked)
            if let playAt = handoff.playAt, !(await self.meet(at: handoff.position, playAt)) { return false }
            Task {
                // The position is read a few times a second, so it is right a moment later.
                try? await Task.sleep(for: .milliseconds(300))
                guard let session = self.session, session.video.id == id, session.phase == .playing else { return }
                TVModel.shared.started(.init(file: handoff.file, position: self.player.livePosition, loadTime: loadTime))
                self.tell()
            }
            return true
        }
    }

    /// Plays a live channel. It has no place to meet the iPad at, so it starts as soon as it can.
    private func open(_ channel: TwitchChannel, from device: String) {
        work?.cancel()
        session?.close()
        live?.close()
        let new = LiveSession(channel)
        (session, live, isStarting, endedAt, origin) = (nil, new, false, nil, device)
        let asked = Date.now
        new.begin()
        tell()
        watch()
        work = Task {
            while new.phase == .opening, !new.isClosed, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard new.phase == .playing, !new.isClosed, !Task.isCancelled else { return }
            tell()
            TVModel.shared.started(.init(file: channel.file, position: 0, loadTime: Date.now.timeIntervalSince(asked)))
        }
    }

    /// Opens the video without playing it. `ready` waits for the right moment, and says whether to play.
    private func begin(_ new: PlayerSession, ready: @escaping @MainActor () async -> Bool) {
        work?.cancel()
        session?.close()
        live?.close()
        (session, live, isStarting, endedAt) = (new, nil, true, nil)
        new.begin()
        tell()
        watch()
        work = Task {
            while new.phase == .opening, !new.isClosed, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled, !new.isClosed else { return }
            guard new.phase == .playing else {
                isStarting = false
                return tell()
            }
            // The kind of picture is known a moment after the video has opened.
            for _ in 0..<20 where player.state.gamma.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            await DisplayMode.match(rate: player.state.rate, gamma: player.state.gamma)
            guard !Task.isCancelled, await ready(), !Task.isCancelled, !new.isClosed else { return }
            player.play()
            isStarting = false
            tell()
        }
    }

    /// Waits until the iPad reaches the place where this video was opened. When that has passed, it goes to a place just ahead of the iPad.
    private func meet(at position: Double, _ playAt: Double) async -> Bool {
        let expected = { position + Date.now.timeIntervalSince1970 - playAt / 1000 }
        for _ in 0..<4 {
            let wait = player.state.position - expected()
            if wait > -0.05, wait < 60 {
                try? await Task.sleep(for: .seconds(max(0, wait - Self.resumeTime)))
                break
            }
            let seeks = player.state.seeks
            session?.seek(to: expected() + 3)
            for _ in 0..<80 where player.state.seeks == seeks { try? await Task.sleep(for: .milliseconds(50)) }
        }
        return !Task.isCancelled
    }

    /// The sound and subtitles that were on at the iPad.
    private static func tracks(of handoff: Message.Handoff, _ id: FileID) -> PlayerSession.CarriedTracks {
        var tracks = PlayerSession.CarriedTracks()
        let memory = { (track: Message.Track) in TrackMemory(language: track.language, name: track.name) }
        if handoff.tracks.audio.indices.contains(handoff.audio) { tracks.audio = memory(handoff.tracks.audio[handoff.audio]) }
        let (kind, rest) = split(handoff.subtitle)
        switch kind {
        case "text": if let index = Int(rest), handoff.tracks.text.indices.contains(index) { tracks.subtitles = memory(handoff.tracks.text[index]) }
        case "srt":
            if let file = FileID(rest) {
                tracks.subtitleFile = .init(id: file, name: handoff.srt.first { $0.file == rest }?.title ?? "")
            }
        case "web":
            if let subtitle = WebSubtitle(handoff.subtitle) { SubtitleFinder.shared.keep(subtitle, for: id) }
            tracks.findsSubtitles = true
        default: break
        }
        return tracks
    }

    /// Text such as `srt:torrent:1:2`, split after its first part.
    private static func split(_ text: String) -> (kind: String, rest: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }

    // MARK: Controls

    func stop() {
        work?.cancel()
        watcher?.cancel()
        session?.close()
        live?.close()
        (session, live, isStarting, origin) = (nil, nil, false, nil)
        DisplayMode.reset()
        tell()
    }

    func tryAgain() {
        isStarting = false
        session?.tryAgain()
        tell()
    }

    /// Plays the next episode or video.
    func next() {
        guard let session else { return }
        endedAt = nil
        if session.hasNextEpisode { session.playNextEpisode() } else { session.playNext(session.endedNext) }
        tell()
    }

    /// A button on the remote of a paired iPad or iPhone.
    func control(_ action: String, number: Double?, text: String?) {
        if let live {
            switch action {
            case "stop": stop()
            case "live": live.open()
            case "play": if player.state.paused { live.togglePause() }
            case "pause": if !player.state.paused { live.togglePause() }
            default: break
            }
            return tell()
        }
        guard let session else { return }
        if action == "stop" {
            // The device carries on with this video, and tells Trakt about it from there on.
            if text == "moved" { TraktStore.shared.handedOver() }
            return stop()
        }
        guard !isStarting else { return }
        switch action {
        case "play": player.play()
        case "pause": player.pause()
        case "seek": if let number { session.seek(to: number) }
        case "next": next()
        case "audio":
            let tracks = session.audioTracks
            if let index = number.map({ Int($0) }), tracks.indices.contains(index) { session.chooseAudio(tracks[index]) }
        case "subtitle": if let text { chooseSubtitle(text, session) }
        default: break
        }
        tell()
    }

    private func chooseSubtitle(_ text: String, _ session: PlayerSession) {
        let (kind, rest) = Self.split(text)
        switch kind {
        case "off": session.chooseSubtitles(PlayerTrack?.none)
        case "text": if let index = Int(rest), session.subtitleTracks.indices.contains(index) { session.chooseSubtitles(session.subtitleTracks[index]) }
        case "srt": if let file = session.subtitleFiles.first(where: { $0.id.description == rest }) { session.chooseSubtitles(file) }
        case "web":
            guard let wanted = WebSubtitle(text) else { return session.findSubtitles() }
            if let now = session.webSubtitle?.subtitle, now.file == wanted.file {
                session.moveSubtitles(by: wanted.shift - now.shift)
            } else {
                session.chooseSubtitles(FoundSubtitle(subtitle: wanted, release: "", isSynced: false))
            }
        default: break
        }
    }

    // MARK: Watching over the video

    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.check()
            }
        }
    }

    private func check() {
        guard session != nil || live != nil else { return }
        let new = read()
        if new.status != state.status || new.file != state.file || new.audio != state.audio || new.subtitle != state.subtitle || new.tracks != state.tracks
            || Date.now.timeIntervalSince(told) >= Self.tellEvery { tell() }
        // A paused video lets the screen saver start.
        UIApplication.shared.isIdleTimerDisabled = !["paused", "ended", "error"].contains(new.status)
        guard let session else { return }
        matchNext(session)
        guard session.phase == .ended, session.nextStreams == nil else { return endedAt = nil }
        let since = endedAt ?? .now
        endedAt = since
        let waited = Date.now.timeIntervalSince(since)
        if session.isCheckingNextEpisode { endedAt = .now } else if waited > (session.canPlayNext ? Self.asksFor : Self.closesAfter) { stop() }
    }

    /// The next video can need another kind of picture. It waits until the TV shows one again.
    private func matchNext(_ session: PlayerSession) {
        guard !isStarting, !isMatching, session.phase == .playing, DisplayMode.differs(player.state.rate, player.state.gamma) else { return }
        isMatching = true
        let wasPlaying = !player.state.paused
        if wasPlaying { player.pause() }
        Task {
            await DisplayMode.match(rate: player.state.rate, gamma: player.state.gamma)
            isMatching = false
            if wasPlaying, self.session === session, !session.isClosed { player.play() }
        }
    }

    /// What plays, as paired devices see it.
    private func read() -> Message.State {
        if let live {
            let status = switch live.phase {
            case .opening: "loading"
            case .failed: "error"
            case .ended: "ended"
            case .playing: player.state.paused ? "paused" : player.state.buffering ? "buffering" : "playing"
            }
            return Message.State(
                status: status, file: live.channel.file, title: live.channel.name, folder: "Twitch", position: 0, duration: 0, audio: 0, subtitle: "off", tracks: .init()
            )
        }
        guard let session else { return Self.idle }
        let now = player.state
        let status = switch session.phase {
        case .opening: "loading"
        case .failed: "error"
        case .ended: "ended"
        case .playing: isStarting ? "loading" : now.paused ? "paused" : now.buffering ? "buffering" : "playing"
        }
        let track = { (track: PlayerTrack) in Message.Track(language: track.language, name: track.title, format: track.format) }
        let audio = session.audioTracks
        let text = session.subtitleTracks
        let subtitle = if let web = session.webSubtitle {
            web.subtitle.text
        } else if session.isFindingSubtitles {
            WebSubtitle.auto
        } else if let file = session.subtitleFile {
            "srt:\(file.id)"
        } else {
            text.firstIndex(where: \.selected).map { "text:\($0)" } ?? "off"
        }
        return Message.State(
            status: status, file: session.video.id.description, title: TitleStore.shared.name(of: session.video), folder: session.video.folderName,
            position: session.position, duration: session.duration, audio: audio.firstIndex(where: \.selected) ?? 0, subtitle: subtitle,
            tracks: .init(audio: audio.map(track), text: text.map(track))
        )
    }

    private func tell() {
        let before = state
        state = read()
        told = .now
        TVModel.shared.send(state)
        if state.status == "error", before.status != "error", let live {
            TVModel.shared.failed(.init(file: live.channel.file, reason: live.failureReason))
        } else if state.status == "error", before.status != "error", let session {
            TVModel.shared.failed(.init(file: session.video.id.description, reason: Self.reason(session.failureCode)))
        }
    }

    /// The reasons that the iPad app explains.
    private static func reason(_ code: String) -> String {
        switch code {
        case "gone": "gone"
        case "key": "noKey"
        case "offline", "link": "link"
        case "not responding", "limit": "torbox"
        default: "format"
        }
    }
}
