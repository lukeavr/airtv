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
    @ObservationIgnored private var positionRead = Date.now
    @ObservationIgnored private var core: MPVCore!
    @ObservationIgnored private var small: SmallPicture!
    @ObservationIgnored private(set) var pictureInPicture: PictureInPicture!
    @ObservationIgnored private var turn = 0

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        small = SmallPicture(output: surface.smallLayer.sampleBufferRenderer)
        core = MPVCore(layer: surface.metalLayer, small: small) { snapshot in
            Task { @MainActor in PlayerModel.shared.update(snapshot) }
        }
        pictureInPicture = PictureInPicture(player: self, layer: surface.smallLayer)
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
    }

    private func update(_ snapshot: PlayerSnapshot) {
        guard snapshot.turn == turn, state != snapshot else { return }
        if state.position != snapshot.position { positionRead = .now }
        state = snapshot
        pictureInPicture.update()
    }

    var isPlaying: Bool { state.startTime != nil && !state.paused && !state.ended }

    /// The position at this moment. The player is only read a few times a second, so the time since then is added.
    var livePosition: Double {
        guard isPlaying, !state.buffering else { return state.position }
        return state.position + min(Date.now.timeIntervalSince(positionRead), 0.5)
    }

    func load(_ request: PlayerRequest) {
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
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        state = PlayerSnapshot()
    }

    func play() { core.setPaused(false) }
    func pause() { core.setPaused(true) }
    func seek(to position: Double) { core.seek(to: position) }
    func select(_ kind: PlayerTrack.Kind, number: Int?) { core.select(kind, number: number) }
    func addSubtitle(_ link: String, title: String) { core.addSubtitle(link, title: title) }
    func prepareSmallPicture(black: Bool) { core.prepareSmallPicture(black: black) }

    func setOutput(_ output: PictureOutput, ready: @escaping () -> Void = {}) {
        core.setOutput(output) {
            Task { @MainActor in
                // The old picture stays until the new one is there.
                if output != .none { PlayerModel.shared.surface.showsSmall = output == .small }
                ready()
            }
        }
    }

    var smallPictureResult: String {
        let result = small.result()
        return "\(result.count) pictures, \(String(format: "%.1f", result.milliseconds)) ms each, decoder \(state.decoder)"
    }
}

final class SurfaceView: UIView {
    let metalLayer = MetalLayer()
    /// Holds the picture for picture in picture. It lies behind the other one.
    let smallLayer = AVSampleBufferDisplayLayer()

    var showsSmall = false {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.isHidden = showsSmall
            CATransaction.commit()
        }
    }

    init() {
        // mpv needs a real size before the view is on screen.
        super.init(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        backgroundColor = .black
        isUserInteractionEnabled = false
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        metalLayer.frame = bounds
        smallLayer.videoGravity = .resizeAspect
        smallLayer.frame = bounds
        layer.addSublayer(smallLayer)
        layer.addSublayer(metalLayer)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1, let window else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.contentsScale = window.screen.nativeScale
        metalLayer.frame = bounds
        smallLayer.frame = bounds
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
