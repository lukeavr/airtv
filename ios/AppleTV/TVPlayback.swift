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

    @ObservationIgnored private(set) var state = Message.State.idle

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var told = Date.distantPast
    @ObservationIgnored private var endedAt: Date?
    @ObservationIgnored private var isMatching = false
    @ObservationIgnored private let player = PlayerModel.shared

    private static let tellEvery = 1.0
    /// Without a next video, the player closes this many seconds after the end.
    private static let closesAfter = 5.0
    /// How long the end screen waits for an answer.
    private static let asksFor = 5 * 60.0

    // MARK: Starting

    /// Plays a video that was chosen here.
    func play(_ video: Video, from position: Double? = nil) {
        origin = nil
        begin(PlayerSession(video, from: position ?? TitleStore.shared.start(of: video), paused: true)) { true }
    }

    /// Carries on with a video from an iPad or iPhone, from the moment it gets there.
    func open(_ handoff: Message.Handoff) {
        if let channel = TwitchChannel(file: handoff.file) { return open(channel, from: handoff.deviceName) }
        guard let video = Video(handoff) else { return TVModel.shared.failed(.init(file: handoff.file, reason: "gone")) }
        let id = video.id
        origin = handoff.deviceName
        let asked = Date.now
        begin(PlayerSession(video, from: handoff.position, paused: true, tracks: .init(handoff, of: id))) { [weak self] in
            guard let self else { return false }
            let loadTime = Date.now.timeIntervalSince(asked)
            if let playAt = handoff.playAt, await self.session?.meet(at: handoff.position, playAt) != true { return false }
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

    /// Plays a live channel that was chosen here, or that a device handed over. It has no place to meet the iPad at, so it starts as soon as it can.
    func open(_ channel: TwitchChannel, from device: String? = nil) {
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
            Homes.shared.current.tv.watched(channel)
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
        session.playWhatFollows()
        tell()
    }

    /// A button on the remote of a paired iPad or iPhone.
    func control(_ action: String, number: Double?, text: String?) {
        if let live {
            if action == "stop" { return stop() }
            live.carryOut(action, text: text)
            return tell()
        }
        guard let session else { return }
        if action == "stop" {
            // The device carries on with this video, and tells Trakt about it from there on.
            if text == "moved" { TraktStore.shared.handedOver() }
            return stop()
        }
        guard !isStarting else { return }
        if action == "next" { return next() }
        session.carryOut(action, number: number, text: text)
        tell()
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
        live?.shared ?? session?.shared(isStarting: isStarting) ?? .idle
    }

    private func tell() {
        let before = state
        state = read()
        told = .now
        TVModel.shared.sendState()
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
        case "ended", "waiting": code
        case "offline", "link": "link"
        case "not responding", "limit": "torbox"
        default: "format"
        }
    }
}
