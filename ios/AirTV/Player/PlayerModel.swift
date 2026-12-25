import AVFoundation
import SwiftUI

@MainActor
final class PlayerModel: ObservableObject {
    static let shared = PlayerModel()

    @Published private(set) var state = PlayerSnapshot()
    private var core: MPVCore?
    private var pendingLoad: (() -> Void)?

    func attach(_ layer: MetalLayer) {
        guard core == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        core = MPVCore(layer: layer) { snapshot in
            Task { @MainActor in
                if PlayerModel.shared.state != snapshot { PlayerModel.shared.state = snapshot }
            }
        }
        pendingLoad?()
        pendingLoad = nil
    }

    func playSample() {
        guard let url = Bundle.main.url(forResource: "sample", withExtension: "mkv") else { return }
        play(url.path, at: 0, loop: true)
    }

    func play(_ address: String, at position: Double, loop: Bool = false) {
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let core else {
            pendingLoad = { [weak self] in self?.core?.load(address, at: position, loop: loop) }
            return
        }
        core.load(address, at: position, loop: loop)
    }

    func togglePause() { core?.setPaused(!state.paused) }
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
