import AVKit

/// Moves the video into a small window over other apps, and back.
@MainActor
final class PictureInPicture: NSObject {
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// From the moment the small window starts to open until it has closed.
    private(set) var isActive = false
    /// The window was closed rather than brought back into the app, or the device was locked.
    var closed: () -> Void = {}
    var skipped: (Double) -> Void = { _ in }

    private let player: PlayerModel
    private let layer: AVSampleBufferDisplayLayer
    private var controller: AVPictureInPictureController?
    /// Runs all the time and is never changed. Every picture is marked with its time, so changing it would hold pictures back.
    private var clock: CMTimebase?
    /// What the clock said at the start of the video, as last told to iOS.
    private var videoStart = 0.0
    private var isReturning = false
    private var askedAt = Date.now
    private var shown: (isPlaying: Bool, duration: Double)?
    /// Skips under way.
    private var skips = 0

    init(player: PlayerModel, layer: AVSampleBufferDisplayLayer) {
        self.player = player
        self.layer = layer
        super.init()
        guard Self.isSupported else { return }
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &clock)
        if let clock {
            // Far from zero, so that the start of the video never comes before it.
            CMTimebaseSetTime(clock, time: CMTime(seconds: 100_000, preferredTimescale: 600))
            CMTimebaseSetRate(clock, rate: 1)
        }
        layer.controlTimebase = clock
        controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
        controller?.delegate = self
    }

    /// Whether leaving the app now would open the small window.
    var opensOnLeaving: Bool {
        controller.map { $0.canStartPictureInPictureAutomaticallyFromInline && $0.isPictureInPicturePossible } ?? false
    }

    func start() {
        guard let controller, !isActive else { return }
        if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        } else {
            log("not possible now")
        }
    }

    func stop() {
        guard isActive else { return }
        askedAt = .now
        controller?.stopPictureInPicture()
    }

    /// Keeps the small window's buttons and progress right. Call this whenever the player changes.
    func update() {
        guard let controller else { return }
        // A paused video stays in the app.
        controller.canStartPictureInPictureAutomaticallyFromInline = player.isPlaying
        let hasDrifted = isActive && player.isPlaying && abs(now - videoStart - player.livePosition) > 0.5
        if hasDrifted || shown?.isPlaying != player.isPlaying || shown?.duration != player.state.duration {
            shown = (player.isPlaying, player.state.duration)
            controller.invalidatePlaybackState()
        }
    }

    private var now: Double { clock.map { CMTimebaseGetTime($0).seconds } ?? 0 }

    private func log(_ text: String) { EventLog.shared.add("Small window: \(text)") }

    private var sinceAsked: String { String(format: "%.2f s", Date.now.timeIntervalSince(askedAt)) }
}

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = true
        isReturning = false
        askedAt = .now
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        log("open after \(sinceAsked)")
        player.refresh()
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        log("did not open, \((error as NSError).domain) \((error as NSError).code)")
        finish()
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        // The player is still on screen behind the small window.
        isReturning = true
        done(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        log("closed, decoder \(player.state.decoder), asked for again \(player.state.chipReturns) times, stalled \(String(format: "%.1f", player.state.stalled)) s since the start")
        finish()
    }

    private func finish() {
        isActive = false
        if UIApplication.shared.applicationState == .background, !isReturning { closed() }
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing {
            player.play()
        } else if skips > 0 {
            // iOS asks for this around a skip, although nobody pressed pause.
            log("kept playing through a skip")
            controller.invalidatePlaybackState()
        } else {
            player.pause()
        }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        let duration = player.state.duration
        // Without a length yet, iOS asks for an endless range.
        guard duration > 0 else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        videoStart = now - player.livePosition
        return CMTimeRange(start: CMTime(seconds: videoStart, preferredTimescale: 600), duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { !player.isPlaying }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void
    ) {
        let seeks = player.state.seeks
        skips += 1
        skipped(interval.seconds)
        Task {
            // Only then does iOS ask where the video is now.
            for _ in 0..<40 where player.state.seeks == seeks { try? await Task.sleep(for: .milliseconds(50)) }
            controller.invalidatePlaybackState()
            done()
            try? await Task.sleep(for: .milliseconds(300))
            skips -= 1
        }
    }
}
