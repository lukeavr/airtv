import AVKit

/// Moves the video into a small window over other apps, and back.
@MainActor
final class PictureInPicture: NSObject {
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    /// From the moment the small window starts to open until it has closed.
    private(set) var isActive = false
    /// The window was closed, rather than brought back into the app.
    var closed: () -> Void = {}
    var skipped: (Double) -> Void = { _ in }

    private let player: PlayerModel
    private let layer: AVSampleBufferDisplayLayer
    private var controller: AVPictureInPictureController?
    private var clock: CMTimebase?
    private var isReturning = false
    private var askedAt = Date.now
    private var shown: (isPlaying: Bool, duration: Double)?

    init(player: PlayerModel, layer: AVSampleBufferDisplayLayer) {
        self.player = player
        self.layer = layer
        super.init()
        guard Self.isSupported else { return }
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &clock)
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
        guard let controller, let clock else { return }
        let state = player.state
        let isMoving = player.isPlaying && !state.buffering
        let expected = CMTimebaseGetTime(clock).seconds
        if abs(expected - state.position) > 0.5 || CMTimebaseGetRate(clock) != (isMoving ? 1 : 0) {
            CMTimebaseSetTime(clock, time: CMTime(seconds: state.position, preferredTimescale: 600))
            CMTimebaseSetRate(clock, rate: isMoving ? 1 : 0)
        }
        // A paused video stays in the app.
        controller.canStartPictureInPictureAutomaticallyFromInline = player.isPlaying
        if shown?.isPlaying != player.isPlaying || shown?.duration != state.duration {
            shown = (player.isPlaying, state.duration)
            controller.invalidatePlaybackState()
        }
    }

    private func log(_ text: String) { EventLog.shared.add("Small window: \(text)") }

    private var sinceAsked: String { String(format: "%.2f s", Date.now.timeIntervalSince(askedAt)) }
}

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = true
        isReturning = false
        askedAt = .now
        player.setOutput(.small) { [weak self] in
            guard let self else { return }
            log("moving picture after \(sinceAsked)")
        }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        log("open after \(sinceAsked)")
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
        log(player.smallPictureResult)
        finish()
    }

    private func finish() {
        isActive = false
        if UIApplication.shared.applicationState != .background {
            player.setOutput(.screen)
        } else if !isReturning {
            // While returning, the picture changes once the app is on screen again.
            closed()
        }
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing { player.play() } else { player.pause() }
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        let duration = player.state.duration
        // Without a length yet, iOS asks for an endless range.
        guard duration > 0 else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        return CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { !player.isPlaying }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void
    ) {
        skipped(interval.seconds)
        done()
    }
}
