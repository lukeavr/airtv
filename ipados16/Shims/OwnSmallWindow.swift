import AVKit

/// Picture in picture on iPadOS 16. The window that iPadOS makes for a video layer stayed empty there, and did not open by itself on leaving AirTV.
///
/// So this uses the window that Apple has for video calls, which AirTV fills itself: the view with the video moves into it, and back again. That
/// window has no buttons for pause and skip. Touch and hold the button in the player opens iPadOS's own kind, to see whether it works now that it is
/// made once the video is on the screen. `SystemPictureInPicture` is the main app's class for it.
@MainActor
final class PictureInPicture: NSObject {
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    var isActive: Bool { system?.isActive ?? isOpen }
    /// The window was closed rather than brought back into the app, or the device was locked.
    var closed: () -> Void = {} { didSet { system?.closed = closed } }
    var skipped: (Double) -> Void = { _ in } { didSet { system?.skipped = skipped } }

    private let player: PlayerModel
    private let layer: AVSampleBufferDisplayLayer
    private var system: SystemPictureInPicture?

    private var controller: AVPictureInPictureController?
    private var source: AVPictureInPictureController.ContentSource?
    private var window: AVPictureInPictureVideoCallViewController?
    /// Where the video is in the app.
    private weak var home: UIView?
    private let sign = UIImageView(image: UIImage(systemName: "pip", withConfiguration: UIImage.SymbolConfiguration(pointSize: 64, weight: .light)))
    private var isOpen = false
    private var isStarting = false
    private var isReturning = false

    init(player: PlayerModel, layer: AVSampleBufferDisplayLayer) {
        self.player = player
        self.layer = layer
        super.init()
        guard Self.isSupported else { return }
        // Runs all the time and is never changed. mpv marks every picture with the time on it.
        var clock: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &clock)
        if let clock {
            CMTimebaseSetTime(clock, time: CMTime(seconds: 100_000, preferredTimescale: 600))
            CMTimebaseSetRate(clock, rate: 1)
        }
        layer.controlTimebase = clock
        sign.tintColor = .white
        sign.contentMode = .center
        sign.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    /// Whether leaving the app now would open the small window.
    var opensOnLeaving: Bool {
        if let system { return system.opensOnLeaving }
        return controller.map { $0.canStartPictureInPictureAutomaticallyFromInline && $0.isPictureInPicturePossible } ?? false
    }

    // MARK: Opening and closing

    func start() {
        guard !isActive else { return }
        if let system {
            system.controller?.canStartPictureInPictureAutomaticallyFromInline = false
            system.controller?.contentSource = nil
            self.system = nil
        }
        guard !isStarting else { return }
        isStarting = true
        update()
        Task {
            // iPadOS takes a moment to accept a window that was only just offered.
            for _ in 0..<20 where controller?.isPictureInPicturePossible != true { try? await Task.sleep(for: .milliseconds(50)) }
            isStarting = false
            if let controller, controller.isPictureInPicturePossible { controller.startPictureInPicture() } else { log("not possible now") }
        }
    }

    /// The kind that iPadOS makes itself.
    func startSystem() {
        guard !isActive, !isStarting else { return }
        if system == nil {
            controller?.contentSource = nil
            (controller, source, window, home) = (nil, nil, nil, nil)
            let system = SystemPictureInPicture(player: player, layer: layer)
            (system.closed, system.skipped) = (closed, skipped)
            self.system = system
            system.update()
        }
        log("iPadOS's own kind")
        Task {
            for _ in 0..<20 where system?.controller?.isPictureInPicturePossible != true { try? await Task.sleep(for: .milliseconds(50)) }
            system?.start()
        }
    }

    func stop() {
        if let system { return system.stop() }
        // Without a source, iPadOS cannot open the window of a player that has closed.
        if isOpen { controller?.stopPictureInPicture() } else { controller?.contentSource = nil }
    }

    /// Call this whenever the player changes.
    func update() {
        if let system { return system.update() }
        guard Self.isSupported else { return }
        findHome()
        guard let source else { return }
        if controller == nil {
            controller = AVPictureInPictureController(contentSource: source)
            controller?.delegate = self
        }
        guard let controller else { return }
        // A paused video stays in the app. A video that fills the screen would open the window anyway, so it is not offered at all then.
        let wanted = player.isPlaying || isOpen || isStarting ? source : nil
        if controller.contentSource !== wanted { controller.contentSource = wanted }
        if controller.canStartPictureInPictureAutomaticallyFromInline != player.isPlaying {
            controller.canStartPictureInPictureAutomaticallyFromInline = player.isPlaying
        }
        if player.state.shape > 0 {
            let size = CGSize(width: 1000, height: (1000 / player.state.shape).rounded())
            if window?.preferredContentSize != size { window?.preferredContentSize = size }
        }
    }

    /// Every player has a view of its own that the video is put in.
    private func findHome() {
        guard !isOpen, let place = player.surface.superview, place.window != nil, place !== home || source == nil else { return }
        home = place
        let window = AVPictureInPictureVideoCallViewController()
        window.preferredContentSize = CGSize(width: 1000, height: 562)
        window.view.backgroundColor = .black
        self.window = window
        source = .init(activeVideoCallSourceView: place, contentViewController: window)
    }

    private func move(into view: UIView) {
        let surface = player.surface
        UIView.performWithoutAnimation {
            view.addSubview(surface)
            surface.frame = view.bounds
        }
    }

    private func log(_ text: String) { EventLog.shared.add("Small window: \(text)") }
}

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isOpen = true
        isReturning = false
        log("opening, \(UIApplication.shared.applicationState == .active ? "in the app" : "on leaving")")
        guard let window else { return }
        if let home {
            sign.frame = home.bounds
            home.addSubview(sign)
        }
        move(into: window.view)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        player.refresh()
        SmallWindow.opened(layer)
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
        log("closed")
        finish()
    }

    private func finish() {
        isOpen = false
        sign.removeFromSuperview()
        // Another player may have taken the video already.
        if let home, let window, player.surface.superview === window.view { move(into: home) }
        if UIApplication.shared.applicationState == .background, !isReturning { closed() }
        player.refresh()
        update()
    }
}
