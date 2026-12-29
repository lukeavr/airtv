import SwiftUI

/// The button that closes the player, made by UIKit. SwiftUI's own did not always answer to the first tap there, playing or paused.
struct ExitButton: UIViewRepresentable {
    var press: () -> Void

    func makeUIView(context: Context) -> ExitView {
        EventLog.shared.add("Player: buttons on screen")
        return ExitView()
    }

    func updateUIView(_ view: ExitView, context: Context) { view.press = press }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ExitView, context: Context) -> CGSize? { CGSize(width: 48, height: 48) }
}

/// Takes the touches itself, without a control or a recogniser that something else could hold back.
final class ExitView: UIView {
    var press: () -> Void = {}
    private let symbol = UIImageView(image: UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)))

    /// How far a finger may be from the button when it lifts.
    private static let room: CGFloat = 60

    init() {
        super.init(frame: .zero)
        symbol.tintColor = .white
        symbol.contentMode = .center
        symbol.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(symbol)
        isAccessibilityElement = true
        accessibilityLabel = "Close"
        accessibilityTraits = .button
        accessibilityIdentifier = "close"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { symbol.alpha = 0.4 }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { symbol.alpha = 1 }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        symbol.alpha = 1
        guard let place = touches.first?.location(in: self), bounds.insetBy(dx: -Self.room, dy: -Self.room).contains(place) else { return }
        press()
    }

    override func accessibilityActivate() -> Bool {
        press()
        return true
    }
}
