import AVFoundation
import SwiftUI

/// The player behind one interface, so that the screens do not depend on mpv.
@MainActor
@Observable
final class PlayerModel {
    static let shared = PlayerModel()

    private(set) var state = PlayerSnapshot()
    /// The one view that shows the video. mpv keeps drawing into it for as long as the app runs.
    @ObservationIgnored let surface = SurfaceView()
    /// A video is open on this device, or on its way.
    @ObservationIgnored private(set) var isInUse = false
    @ObservationIgnored private var positionRead = Date.now
    @ObservationIgnored private var core: MPVCore!
    @ObservationIgnored private(set) var pictureInPicture: PictureInPicture!
    @ObservationIgnored private var turn = 0

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        core = MPVCore(layer: surface.videoLayer) { snapshot in
            Task { @MainActor in PlayerModel.shared.update(snapshot) }
        }
        pictureInPicture = PictureInPicture(player: self, layer: surface.videoLayer)
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            // A phone call or another app has taken the sound.
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in PlayerModel.shared.pause() }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            // Headphones were unplugged.
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in PlayerModel.shared.pause() }
        }
        center.addObserver(forName: ScreenLock.locked, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let small = PlayerModel.shared.pictureInPicture!
                if small.isActive { small.closed() }
            }
        }
    }

    private func update(_ snapshot: PlayerSnapshot) {
        guard snapshot.turn == turn, state != snapshot else { return }
        if state.position != snapshot.position { positionRead = .now }
        state = snapshot
        reviveLayer()
        pictureInPicture.update()
    }

    var isPlaying: Bool { state.startTime != nil && !state.paused && !state.ended }

    /// The position at this moment. The player is only read a few times a second, so the time since then is added.
    var livePosition: Double {
        guard isPlaying, !state.buffering else { return state.position }
        return state.position + min(Date.now.timeIntervalSince(positionRead), 0.5)
    }

    func load(_ request: PlayerRequest) {
        isInUse = true
        TVControls.shared.update()
        try? AVAudioSession.sharedInstance().setActive(true)
        turn += 1
        state = PlayerSnapshot()
        core.load(request, turn: turn)
    }

    /// `isLast` hands the sound back to other apps. Between two videos, AirTV keeps it.
    func stop(isLast: Bool = false) {
        turn += 1
        let turn = turn
        core.stop(turn: turn) {
            Task { @MainActor in
                // iOS refuses this while sound is still playing, so it waits until the player has stopped.
                guard isLast, PlayerModel.shared.turn == turn else { return }
                PlayerModel.shared.isInUse = false
                TVControls.shared.update()
                // The TV's controls need the sound too.
                if TVControls.shared.isOn { return }
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        state = PlayerSnapshot()
    }

    func play() { core.setPaused(false) }
    func pause() { core.setPaused(true) }
    func seek(to position: Double) { core.seek(to: position) }
    func select(_ kind: PlayerTrack.Kind, number: Int?) { core.select(kind, number: number) }
    func addSubtitle(_ link: String, title: String, shift: Double = 0, speed: Double = 1) {
        core.addSubtitle(link, title: title, shift: shift, speed: speed)
    }
    func shiftSubtitles(to shift: Double) { core.shiftSubtitles(to: shift) }

    /// The video can be seen again, in the app or in the small window.
    func refresh() {
        reviveLayer()
        core.refresh()
    }

    /// iOS can stop the layer while the app is away. It then ignores every picture until it is emptied.
    private func reviveLayer() {
        guard surface.videoLayer.requiresFlushToResumeDecoding,
              pictureInPicture.isActive || UIApplication.shared.applicationState != .background else { return }
        surface.videoLayer.flush()
        EventLog.shared.add("Picture: iOS had stopped it, started again")
    }
}

final class SurfaceView: UIView {
    /// Shows the video. Picture in picture takes over this same layer.
    let videoLayer = AVSampleBufferDisplayLayer()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        backgroundColor = .black
        isUserInteractionEnabled = false
        videoLayer.videoGravity = .resizeAspect
        videoLayer.preferredDynamicRange = .high
        videoLayer.frame = bounds
        layer.addSublayer(videoLayer)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }
}

/// Places the video on a screen.
struct PlayerSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        let surface = PlayerModel.shared.surface
        surface.frame = holder.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(surface)
        return holder
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
