import SwiftUI

/// The button that closes the player, made by UIKit. SwiftUI's own did not always answer to the first tap there, playing or paused.
struct ExitButton: UIViewRepresentable {
    var press: () -> Void

    func makeUIView(context: Context) -> Control { Control() }
    func updateUIView(_ view: Control, context: Context) { view.press = press }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? { CGSize(width: 48, height: 48) }

    final class Control: UIControl {
        var press: () -> Void = {}
        private let symbol = UIImageView(image: UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)))

        init() {
            super.init(frame: .zero)
            symbol.tintColor = .white
            symbol.contentMode = .center
            symbol.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(symbol)
            addTarget(self, action: #selector(pressed), for: .touchUpInside)
            isAccessibilityElement = true
            accessibilityLabel = "Close"
            accessibilityTraits = .button
            accessibilityIdentifier = "close"
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override var isHighlighted: Bool { didSet { symbol.alpha = isHighlighted ? 0.4 : 1 } }

        /// A finger that moves a little while it is lifted still counts.
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -18, dy: -18).contains(point) }

        @objc private func pressed() { press() }
    }
}
