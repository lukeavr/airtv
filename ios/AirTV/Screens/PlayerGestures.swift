import MediaPlayer
import SwiftUI

/// Touches on the picture: taps, a two-finger tap, and swipes up or down on each side.
struct PlayerGestures: UIViewRepresentable {
    enum Swipe: Equatable { case brightness, volume }

    /// Where a tap was, and the width of the picture.
    var tapped: (CGPoint, _ width: CGFloat) -> Void
    var twoFingerTapped: () -> Void
    /// The new level from 0 to 1, or nil when the finger lifts.
    var swiped: (Swipe, Double?) -> Void

    func makeUIView(context: Context) -> GestureView { GestureView() }

    func updateUIView(_ view: GestureView, context: Context) { view.gestures = self }

    static func dismantleUIView(_ view: GestureView, coordinator: ()) { view.restoreBrightness() }
}

final class GestureView: UIView, UIGestureRecognizerDelegate {
    var gestures: PlayerGestures?

    /// Apps cannot set the system volume directly. Moving the slider in Apple's own volume view does it,
    /// and having that view on screen also hides the system's volume display.
    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
    private var swipe: (kind: PlayerGestures.Swipe, start: Double)?
    /// The brightness before the first swipe. The screen is kept with it, because this view has left it by the time the player closes.
    private var brightnessBefore: (screen: UIScreen, level: CGFloat)?

    /// Swipes that start this close to the top or bottom belong to the system.
    private static let edge: CGFloat = 40
    /// The part of the height that covers the whole range.
    private static let range: CGFloat = 0.7

    init() {
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        volumeView.isAccessibilityElement = false
        volumeView.accessibilityElementsHidden = true
        clipsToBounds = true
        addSubview(volumeView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let twoFingers = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped))
        twoFingers.numberOfTouchesRequired = 2
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        [tap, twoFingers, pan].forEach(addGestureRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func restoreBrightness() {
        if let (screen, level) = brightnessBefore { screen.brightness = level }
        brightnessBefore = nil
    }

    private var screen: UIScreen? { window?.windowScene?.screen ?? volumeView.window?.windowScene?.screen }
    private var volumeSlider: UISlider? { volumeView.subviews.lazy.compactMap { $0 as? UISlider }.first }

    @objc private func tapped(_ tap: UITapGestureRecognizer) { gestures?.tapped(tap.location(in: self), bounds.width) }
    @objc private func twoFingerTapped() { gestures?.twoFingerTapped() }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
        let (speed, moved, place) = (pan.velocity(in: self), pan.translation(in: self), pan.location(in: self))
        let start = place.y - moved.y
        return abs(speed.y) > abs(speed.x) * 1.5 && start > Self.edge && start < bounds.height - Self.edge
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            if pan.location(in: self).x > bounds.midX {
                swipe = (.volume, Double(AVAudioSession.sharedInstance().outputVolume))
            } else if let screen {
                brightnessBefore = brightnessBefore ?? (screen, screen.brightness)
                swipe = (.brightness, screen.brightness)
            }
        case .changed:
            guard let swipe else { return }
            let level = min(1, max(0, swipe.start - pan.translation(in: self).y / (bounds.height * Self.range)))
            switch swipe.kind {
            case .volume:
                volumeSlider?.setValue(Float(level), animated: false)
                volumeSlider?.sendActions(for: .valueChanged)
            case .brightness:
                screen?.brightness = level
            }
            gestures?.swiped(swipe.kind, level)
        default:
            if let swipe { gestures?.swiped(swipe.kind, nil) }
            swipe = nil
        }
    }
}

/// Circles that spread from each tap.
struct Ripples: View {
    struct Ripple: Identifiable, Equatable {
        let id = UUID()
        var place: CGPoint
    }

    var ripples: [Ripple]

    var body: some View {
        ZStack {
            ForEach(ripples) { RippleCircle(place: $0.place) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct RippleCircle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var place: CGPoint
    @State private var hasSpread = false

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.22))
            Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2)
        }
        .frame(width: 260, height: 260)
        .scaleEffect(hasSpread || reduceMotion ? 1 : 0.15)
        .opacity(hasSpread ? 0 : 1)
        .position(place)
        .onAppear { withAnimation(.easeOut(duration: 0.65)) { hasSpread = true } }
    }
}

/// The volume or brightness while swiping.
struct LevelIndicator: View {
    var kind: PlayerGestures.Swipe
    var level: Double

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: kind == .volume ? "speaker.wave.3.fill" : "sun.max.fill", variableValue: kind == .volume ? level : nil)
                .frame(width: 28)
            Capsule().fill(.white.opacity(0.28))
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 150 * level) }
                .frame(width: 150, height: 5)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 48)
        .glassEffect(.regular, in: .capsule)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
