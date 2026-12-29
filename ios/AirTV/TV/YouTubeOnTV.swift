import Foundation

/// Plays YouTube in YouTube's own app on the TV in use, and knows what plays there.
///
/// The YouTube page plays on until the TV has the video. After pairing once with the TV's code, this device can also pause,
/// skip and replace the video. Without that, it can only open it.
@MainActor @Observable
final class YouTubeOnTV {
    static let shared = YouTubeOnTV()

    private(set) var isStarting = false
    /// Set to show the remote for what YouTube plays on the TV.
    var showsRemote = false
    /// What went wrong, or what to know, in a line above the bottom bar.
    var notice: String?
    /// The notice is about pairing, and gets a button for it.
    private(set) var offersPairing = false
    /// The remote control of YouTube's app, for the TV in use when it was last needed.
    private(set) var remote: YouTubeRemote?
    /// The names of videos, by their ID. Only for the screen.
    private(set) var names: [String: String] = [:]

    private var remoteTV: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    /// A video from the TV or another device opens on the page, so it does not go to the TV.
    @ObservationIgnored var isBringingBack = false
    @ObservationIgnored private var isHandingOver = false
    /// While a video goes from the page to the TV or back, the page has the sound of this device. The controls for the TV would stop it.
    var isPageInCharge: Bool { isHandingOver || isBringingBack }
    private var isStopping = false
    /// The page shows a video that was not sent to the TV.
    @ObservationIgnored private var isPagePlaying = false
    /// The video that was last sent, because the page can name the same one twice for one tap.
    @ObservationIgnored private var sent: (video: String, time: Date)?

    private struct Failure: Error { var text: String }

    private static let store = "youtube-started"
    /// After a visit to another app, AirTV looks for a video that it started this long ago at most.
    private static let memory: TimeInterval = 6 * 3600
    private static let startLimit = 25.0
    /// How long YouTube's app gets to say what it plays, after it has been opened and asked for the video.
    private static let answerLimit = 15.0
    /// A smaller difference between this device and the TV is not worth a jump.
    private static let closeEnough = 2.0
    /// About how long the TV takes to jump.
    private static let jumpTime = 1.0

    private init() {}

    /// Such as after pairing. Changes with the TV in use.
    func useCurrentTV() -> YouTubeRemote? {
        let id = TVModel.shared.paired?.id
        if id != remoteTV || remote == nil {
            remote?.disconnect()
            remoteTV = id
            remote = id.map { YouTubeRemote(tv: $0) }
            remote?.changed = { [weak self] in self?.tell() }
        }
        return remote
    }

    /// Control Centre, the lock screen and the volume buttons work what YouTube plays, as they do for AirTV's own videos.
    private func tell() {
        TVControls.shared.update()
        guard let video, names[video] == nil else { return }
        Task {
            await findName(of: video)
            if names[video] != nil { TVControls.shared.update() }
        }
    }

    /// YouTube has a video on the TV in use, even when it is paused.
    var isPlaying: Bool {
        guard !isStopping, let remote, remoteTV == TVModel.shared.paired?.id else { return false }
        return remote.isConnected && remote.state.video != nil && remote.state.status != .stopped
    }

    var isPaused: Bool { remote?.state.status == .paused }
    var video: String? { isPlaying ? remote?.state.video : nil }
    var name: String? { video.flatMap { name(of: $0) } }
    func name(of video: String) -> String? { names[video] }

    // MARK: Handing over and replacing

    /// Call this with each address that YouTube's page goes to. Returns true when the video goes to the TV instead of playing on the page.
    /// As with the library, that happens while the TV is playing something. A Short stays, because the page goes from one to the next.
    /// So does the video after one that plays on the page, because YouTube also goes on to the next by itself.
    func takes(_ url: URL) -> Bool {
        guard let video = YouTubeVideo(url.absoluteString), !url.path.hasPrefix("/shorts/") else {
            isPagePlaying = false
            return false
        }
        if isBringingBack || isPagePlaying {
            isPagePlaying = true
            return false
        }
        if let sent, sent.video == video.id, Date.now.timeIntervalSince(sent.time) < 3 { return true }
        let tv = TVModel.shared
        guard isPlaying || tv.isPlaying && !tv.isReconnecting && tv.step == nil else {
            isPagePlaying = true
            return false
        }
        if video.id == self.video {
            // It is on the TV already.
            sent = (video.id, .now)
            if isPaused { pauseOrPlay() }
            return true
        }
        play(video)
        return true
    }

    /// The page opened again on YouTube's other site, so its video is not a new choice.
    func stays(_ url: URL) { isPagePlaying = YouTubeVideo(url.absoluteString) != nil && !url.path.hasPrefix("/shorts/") }

    /// Plays a video on the TV. With a page, it plays on there until the TV has it, and the TV goes on from the same place.
    func play(_ video: YouTubeVideo, from page: YouTubePage? = nil) {
        work?.cancel()
        attempt += 1
        let mine = attempt
        sent = nil
        if page == nil { sent = (video.id, .now) }
        (isStarting, notice, offersPairing) = (true, nil, false)
        isHandingOver = page != nil
        TVControls.shared.update()
        work = Task {
            do {
                try await move(video, page)
            } catch is CancellationError {
                // Cancelled by hand, or another video was chosen.
            } catch {
                guard mine == attempt else { return }
                let summary = (error as? YouTubeRemote.Problem)?.summary ?? (error as? TVError)?.summary ?? "no start"
                log("handoff failed, \(summary)")
                notice = (error as? Failure)?.text ?? "\(TVModel.shared.name) did not start the video. Try again."
            }
            guard mine == attempt else { return }
            (isStarting, isHandingOver) = (false, false)
            // A page that played, even for a moment, had the sound. Now that it is quiet, the buttons can work the TV.
            TVControls.shared.returned()
        }
    }

    func cancel() {
        attempt += 1
        work?.cancel()
        (isStarting, isHandingOver) = (false, false)
        TVControls.shared.update()
    }

    private func move(_ video: YouTubeVideo, _ page: YouTubePage?) async throws {
        let tv = TVModel.shared
        let begun = Date.now
        guard let remote = useCurrentTV() else { throw Failure(text: "Add a TV in Settings first.") }
        let wasPlaying = isPlaying
        if !wasPlaying { try await tv.makeWayForYouTube() }
        try Task.checkCancellation()
        var video = video
        if let place = await page?.place(), place.video == video.id, !place.isAdvert {
            video.start = place.isLive ? 0 : Int(place.position)
        }
        guard remote.isPaired else {
            if let problem = await tv.openYouTube(video) { throw Failure(text: problem) }
            // YouTube does not say when it starts, so this gives it a moment.
            try await Task.sleep(for: .seconds(5))
            await pause(page)
            offersPairing = true
            notice = "To pause, skip and change videos from here, link this device with YouTube on \(tv.name)."
            return log("sent without pairing")
        }
        remember(true)
        var problem: String?
        if wasPlaying {
            try await remote.play(video)
        } else {
            problem = await tv.openYouTube(video)
            try Task.checkCancellation()
            // The app starts the video from its link. Where it does not, it gets it once more over the remote control.
            if try await !wait(8, remote, until: { remote.state.video == video.id }) {
                do { try await remote.play(video) } catch let error as YouTubeRemote.Problem {
                    log("did not take the video, \(error.summary)")
                }
            }
        }
        let hasStarted = try await wait(wasPlaying ? Self.startLimit : Self.answerLimit, remote) {
            // An advert, or a TV that names the video in another way, counts too when YouTube has only just opened.
            (remote.state.video == video.id || !wasPlaying) && [.playing, .advert].contains(remote.state.status)
        }
        if !hasStarted, !wasPlaying, problem == nil, page != nil, remote.state.video == nil {
            // YouTube took the link, so the video most likely plays there. Only the remote control does not answer.
            await pause(page)
            offersPairing = true
            notice = "\(tv.name) opened YouTube, but does not answer this device. Link them again to pause and skip from here."
            return log("no answer after opening")
        }
        guard hasStarted else { throw Failure(text: problem ?? "\(tv.name) did not start the video. Try again.") }
        log("started \(Int(Date.now.timeIntervalSince(begun).rounded())) s after the tap")
        // As with a video from the library, the remote opens after a handover. After a choice for the TV, browsing goes on.
        if page != nil { showsRemote = true }
        // The page stops in any case. Its place is only needed for going on from there.
        if let place = await page?.place(), place.video == video.id, remote.state.video == video.id, remote.state.status == .playing,
           !place.isLive, !place.isAdvert {
            let gap = remote.position(at: .now) - place.position
            log("\(Int(abs(gap).rounded())) s \(gap < 0 ? "behind" : "ahead")")
            // The page does not wait for this.
            if abs(gap) > Self.closeEnough { Task { try? await remote.seek(to: place.position + Self.jumpTime) } }
        }
        await pause(page)
    }

    private func pause(_ page: YouTubePage?) async {
        guard let page else { return }
        isPagePlaying = false
        if await !page.pause() { log("the page did not stop") }
        await page.closeSmallWindow()
    }

    /// Waits for the TV, and connects again when YouTube's app has only just opened.
    private func wait(_ limit: Double, _ remote: YouTubeRemote, until isDone: () -> Bool) async throws -> Bool {
        let begun = Date.now
        while !isDone() {
            guard Date.now.timeIntervalSince(begun) < limit else { return false }
            if !remote.isConnected {
                try? await remote.connect()
                if !remote.isConnected { try await Task.sleep(for: .seconds(1)) }
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return true
    }

    // MARK: Bringing a video back

    /// Plays the TV's video on YouTube's page on this device, and stops the TV once it does.
    func playHere(on page: YouTubePage) {
        guard let remote, let video else { return }
        let isMoving = remote.state.status == .playing
        cancel()
        (isBringingBack, notice, offersPairing) = (true, nil, false)
        TVControls.shared.update()
        page.load(YouTubeVideo(id: video, start: Int(remote.position(at: .now))))
        work = Task {
            defer {
                isBringingBack = false
                TVControls.shared.update()
            }
            let begun = Date.now
            while Date.now.timeIntervalSince(begun) < 20, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let place = await page.place(), place.video == video, place.isPlaying else { continue }
                let position = remote.position(at: .now)
                if isMoving, !place.isLive, !place.isAdvert, abs(position - place.position) > Self.closeEnough { await page.seek(to: position) }
                log("back here after \(Int(Date.now.timeIntervalSince(begun).rounded())) s")
                return stop()
            }
            if !Task.isCancelled { notice = "YouTube did not start here by itself. \(TVModel.shared.name) plays on." }
        }
    }

    // MARK: The remote

    func pauseOrPlay() {
        let isPaused = isPaused
        command("pause or play") { if isPaused { try await $0.resume() } else { try await $0.pause() } }
    }

    func seek(to position: Double) { command("seek") { try await $0.seek(to: position) } }

    /// The qualities to choose from, by name. Empty when the TV does not offer them.
    var qualities: [String] { isPlaying ? (remote?.state.qualities ?? []).map(YouTubeQuality.name) : [] }
    var quality: String { remote?.state.quality.map(YouTubeQuality.name) ?? YouTubeQuality.automatic }

    func choose(quality name: String) {
        guard let height = YouTubeQuality.height(name), let video else { return }
        command("quality") { remote in
            try await remote.setQuality(height)
            // The TV says so when it changes. With Auto, it can go on telling the quality that plays.
            try await Task.sleep(for: .seconds(6))
            let youTube = YouTubeOnTV.shared
            youTube.log("quality \(name) asked, \(youTube.quality) in use")
            if height != 0, youTube.video == video, youTube.quality != name { youTube.notice = "YouTube on \(TVModel.shared.name) did not change the quality." }
        }
    }

    func stop() {
        remember(false)
        isStopping = true
        TVControls.shared.update()
        command("stop") { remote in
            defer {
                YouTubeOnTV.shared.isStopping = false
                remote.disconnect()
            }
            // One of the two is enough. Not every version of YouTube's app knows how to stop.
            try await remote.pause()
            try? await remote.stop()
        }
    }

    private func command(_ name: String, _ action: @escaping (YouTubeRemote) async throws -> Void) {
        guard let remote else {
            isStopping = false
            return
        }
        Task {
            do { try await action(remote) } catch {
                log("\(name) failed, \((error as? YouTubeRemote.Problem)?.summary ?? "no answer")")
                notice = "\(TVModel.shared.name) did not answer."
            }
        }
    }

    /// AirTV itself plays on the TV now, so YouTube no longer does.
    func leftScreen() {
        guard remote?.isConnected == true else { return }
        remember(false)
        remote?.disconnect()
    }

    /// Call when the app comes back on screen. iOS closes the connection while AirTV is away.
    func returned() {
        guard !isStarting, let id = TVModel.shared.paired?.id, let started = Self.started[id],
              Date.now.timeIntervalSince(started) < Self.memory, let remote = useCurrentTV(), remote.isPaired, !remote.isConnected else { return }
        Task { try? await remote.connect() }
    }

    private static var started: [String: Date] {
        get { UserDefaults.standard.dictionary(forKey: store) as? [String: Date] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: store) }
    }

    private func remember(_ isStarted: Bool) {
        if let remoteTV { Self.started[remoteTV] = isStarted ? Date.now : nil }
    }

    /// YouTube was switched off in Settings. What the TV plays goes on there, and the link with it is kept.
    func switchedOff() {
        cancel()
        remote?.disconnect()
        (notice, offersPairing, isPagePlaying) = (nil, false, false)
    }

    func forgetAll() {
        cancel()
        remote?.disconnect()
        (remote, remoteTV, notice, names) = (nil, nil, nil, [:])
        Self.started = [:]
        YouTubeRemote.forgetAll()
    }

    // MARK: Names

    /// The TV tells only a video's ID. YouTube gives its name to anyone who asks.
    func findName(of video: String) async {
        guard names[video] == nil, YouTubeVideo.isID(video),
              let url = URL(string: "https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v%3D\(video)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let name = answer["title"] as? String else { return }
        names[video] = name
    }

    private func log(_ text: String) { EventLog.shared.add("YouTube on the TV: \(text)") }
}

/// YouTube on the TV, for what works every place where a video plays. The volume is the TV's own.
@MainActor
final class YouTubeSource: PlaybackSource {
    static let shared = YouTubeSource()

    private var youTube: YouTubeOnTV { .shared }
    private var tv: TVModel { .shared }

    let sourceID = "youtube-on-tv"
    var name: String { tv.name }
    var symbol: String { tv.symbol }
    var isReconnecting: Bool { false }
    var notice: String? { youTube.notice }
    var volume: Double? { tv.volume }
    var livePosition: Double { youTube.remote?.position(at: .now) ?? 0 }

    var state: Message.State? {
        guard !youTube.isPageInCharge, let video = youTube.video, let now = youTube.remote?.state else { return nil }
        let status = switch now.status {
        case .paused: "paused"
        case .loading: "loading"
        case .playing, .advert, .stopped: "playing"
        }
        return Message.State(
            status: status, title: youTube.name(of: video) ?? "YouTube", folder: "YouTube", position: now.position, duration: now.duration, audio: 0,
            subtitle: "off", tracks: .init(),
            quality: youTube.qualities.isEmpty ? nil : .init(names: youTube.qualities, now: youTube.quality)
        )
    }

    func control(_ action: String, _ value: Message.Control.Value?) {
        switch action {
        case "play": if youTube.isPaused { youTube.pauseOrPlay() }
        case "pause": if !youTube.isPaused { youTube.pauseOrPlay() }
        case "stop": youTube.stop()
        case "quality": if case .text(let name)? = value { youTube.choose(quality: name) }
        default: break
        }
    }

    func seek(to position: Double) { youTube.seek(to: max(0, position)) }
    func stop(moved: Bool) { youTube.stop() }
    func loadVolume() async { await tv.loadVolume() }
    func setVolume(_ level: Double) { tv.setVolume(level) }
    func changeVolume(presses: Int) { tv.changeVolume(presses: presses) }
}
