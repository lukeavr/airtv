import AVFoundation
import SwiftUI

@MainActor
final class PlayerModel: ObservableObject {
    static let shared = PlayerModel()

    @Published private(set) var state = PlayerSnapshot()
    /// The web link being played, or nil for the sample.
    private(set) var link: String?
    private var positionRead = Date.now
    private var core: MPVCore?
    private var pendingLoad: (() -> Void)?

    func attach(_ layer: MetalLayer) {
        guard core == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        core = MPVCore(layer: layer) { snapshot in
            Task { @MainActor in
                PlayerModel.shared.update(snapshot)
            }
        }
        pendingLoad?()
        pendingLoad = nil
    }

    private func update(_ snapshot: PlayerSnapshot) {
        guard state != snapshot else { return }
        if state.position != snapshot.position { positionRead = .now }
        state = snapshot
    }

    /// The position at this moment. The player is only read a few times a second, so the time since then is added.
    var livePosition: Double {
        guard isPlaying, !state.buffering else { return state.position }
        return state.position + min(Date.now.timeIntervalSince(positionRead), 0.5)
    }

    func playSample() {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "mkv") else { return }
        play(url.path, at: 0, loop: true)
    }

    func play(_ address: String, at position: Double, loop: Bool = false) {
        link = address.hasPrefix("http") ? address : nil
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let core else {
            pendingLoad = { [weak self] in self?.core?.load(address, at: position, loop: loop) }
            return
        }
        core.load(address, at: position, loop: loop)
    }

    func togglePause() { core?.setPaused(!state.paused) }
    func pause() { core?.setPaused(true) }
    func skip(_ seconds: Double) { core?.skip(seconds) }
    func select(_ kind: PlayerTrack.Kind, number: Int?) { core?.select(kind, number: number) }

    func enterBackground(keepSound: Bool) {
        if !keepSound { core?.setPaused(true) }
        core?.setPictureEnabled(false)
    }

    func enterForeground() { core?.setPictureEnabled(true) }

    var isPlaying: Bool { state.startTime != nil && !state.paused }
}

/// Shows the video.
struct PlayerSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> SurfaceView { SurfaceView() }
    func updateUIView(_ view: SurfaceView, context: Context) {}

    final class SurfaceView: UIView {
        private let metalLayer = MetalLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            metalLayer.framebufferOnly = true
            metalLayer.backgroundColor = UIColor.black.cgColor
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
            CATransaction.commit()
            PlayerModel.shared.attach(metalLayer)
        }
    }
}
