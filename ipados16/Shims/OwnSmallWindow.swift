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
    /// AirTV closed right after this window was offered, in this same build. Videos have to play, so it is not offered again.
    private let isOff = PictureInPicture.trial == EventLog.App.build

    /// The build in which the window was offered and AirTV has not yet gone on for a few seconds after that.
    private static var trial: String? {
        get { UserDefaults.standard.string(forKey: "smallWindowTrial") }
        set {
            UserDefaults.standard.set(newValue, forKey: "smallWindowTrial")
            UserDefaults.standard.synchronize()
        }
    }
    /// The window was offered before in this visit.
    private static var hasPassed = false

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
        if isOff { log("switched off, because AirTV closed right after it was offered") }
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
        if isOff { return startSystem() }
        isStarting = true
        update()
        Task {
            // iPadOS takes a moment to accept a window that was only just offered.
            for _ in 0..<20 where controller?.isPictureInPicturePossible != true { try? await Task.sleep(for: .milliseconds(50)) }
            if let controller, controller.isPictureInPicturePossible { controller.startPictureInPicture() } else { log("not possible now") }
            // A paused video would otherwise take the window back before it is open.
            try? await Task.sleep(for: .seconds(1))
            isStarting = false
        }
    }

    /// The kind that iPadOS makes itself.
    func startSystem() {
        guard !isActive, !isStarting else { return }
        if system == nil {
            withdraw()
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
        // Without a controller, iPadOS cannot open the window of a player that has closed.
        if isOpen { controller?.stopPictureInPicture() } else { withdraw() }
    }

    /// Call this whenever the player changes.
    func update() {
        if let system { return system.update() }
        guard Self.isSupported, !isOff else { return }
        // A paused video stays in the app. One that fills the screen would open the window anyway, so then nothing is offered at all.
        guard player.isPlaying || isOpen || isStarting else { return withdraw() }
        findHome()
        guard let source else { return }
        if controller == nil {
            controller = AVPictureInPictureController(contentSource: source)
            controller?.delegate = self
        }
        guard let controller else { return }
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
        guard !isOpen, !isStarting || source == nil, let place = player.surface.superview, place.window != nil, place !== home || source == nil else { return }
        home = place
        tryOut()
        let window = AVPictureInPictureVideoCallViewController()
        window.preferredContentSize = CGSize(width: 1000, height: 562)
        window.view.backgroundColor = .black
        self.window = window
        source = .init(activeVideoCallSourceView: place, contentViewController: window)
        controller = nil
    }

    /// Notes that the window is about to be offered, and takes the note away once AirTV has gone on for a few seconds.
    private func tryOut() {
        guard !Self.hasPassed else { return }
        Self.hasPassed = true
        Self.trial = EventLog.App.build
        log("offered for the first time")
        Task {
            try? await Task.sleep(for: .seconds(4))
            Self.trial = nil
            log("still going")
        }
    }

    private func withdraw() {
        guard controller != nil || source != nil else { return }
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        controller?.delegate = nil
        (controller, source, window) = (nil, nil, nil)
        home = nil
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
        // The controller may go here, but not while it is still telling that it stopped.
        Task { update() }
    }
}
