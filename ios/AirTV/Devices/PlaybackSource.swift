import Foundation

/// Where a video plays that this device can control: the TV in use, or another iPhone or iPad. The remote, the bar above the bottom bar and
/// the volume buttons work every one of them in the same way.
@MainActor
protocol PlaybackSource: AnyObject {
    var sourceID: String { get }
    var name: String { get }
    var symbol: String { get }
    var state: Message.State? { get }
    var isReconnecting: Bool { get }
    /// One line for the remote, such as why the video could not be moved.
    var notice: String? { get }
    /// From 0 to 100. Nil when it is not known.
    var volume: Double? { get }
    /// The position at this moment.
    var livePosition: Double { get }

    func control(_ action: String, _ value: Message.Control.Value?)
    func seek(to position: Double)
    /// `moved` says that another device carries on with the video, and tells Trakt about it.
    func stop(moved: Bool)
    func loadVolume() async
    func setVolume(_ level: Double)
    func changeVolume(presses: Int)
}

extension PlaybackSource {
    func control(_ action: String) { control(action, nil) }
    func stop() { stop(moved: false) }

    /// A video is there, even when it is paused.
    var isPlaying: Bool { state.map { !["idle", "ended", "error"].contains($0.status) } ?? false }

    var video: Video? { state?.file.flatMap(FileID.init).flatMap { AppModel.shared.video($0) } }

    /// The live channel that plays there.
    var channel: TwitchChannel? { state?.file.flatMap { TwitchChannel(file: $0) } }

    /// The video that plays there on YouTube's own page.
    var youTube: YouTubeFile? { state?.file.flatMap { YouTubeFile(file: $0) } }

    /// Without a position or a length.
    var isLive: Bool { channel != nil || youTube?.isLive == true }

    /// What plays there, by its real name when this device knows the video.
    var caption: Caption? {
        guard let state, isPlaying else { return nil }
        return video.map { TitleStore.shared.caption(for: $0) } ?? Caption(title: state.title ?? "Video", detail: state.folder ?? "")
    }

    var playingName: String? { video.map { TitleStore.shared.name(of: $0) } ?? state?.title }
}

/// Moves a video from the TV or another device to this one.
@MainActor
enum MoveHere {
    private static var openTimes = SavedFile<LoadTimes>("open-times").load() ?? LoadTimes()

    /// How far ahead of the other device this one opens a video, so that it is ready when the other gets there.
    static var openingTime: Double { openTimes.lead(woken: false) }

    /// Starts the opened video at the moment the other device reaches the same place, then stops it there.
    static func finish(_ session: PlayerSession, from source: any PlaybackSource, isMoving: Bool) async {
        let player = PlayerModel.shared
        let begun = Date.now
        while session.phase == .opening, !session.isClosed { try? await Task.sleep(for: .milliseconds(50)) }
        guard session.phase == .playing, !session.isClosed else { return }
        guard isMoving else { return source.stop(moved: TraktStore.shared.isSignedIn) }
        openTimes.add(Date.now.timeIntervalSince(begun), woken: false)
        SavedFile<LoadTimes>("open-times").save(openTimes)
        for _ in 0..<4 where player.state.paused && source.state?.status == "playing" {
            let wait = player.state.position - source.livePosition
            if wait > -0.05, wait < 20 {
                try? await Task.sleep(for: .seconds(max(0, wait - PlayerSession.resumeTime)))
                break
            }
            // The other device is already past this place, or was moved.
            let seeks = player.state.seeks
            session.seek(to: source.livePosition + 3)
            for _ in 0..<80 where player.state.seeks == seeks { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !session.isClosed else { return }
        let gap = player.state.position - source.livePosition
        player.play()
        // This device tells Trakt about the video from here on.
        source.stop(moved: TraktStore.shared.isSignedIn)
        EventLog.shared.add(
            "Moved here from \(source.symbol) after \(seconds(Date.now.timeIntervalSince(begun))), \(seconds(abs(gap))) \(gap >= 0 ? "ahead" : "behind")"
        )
    }
}
