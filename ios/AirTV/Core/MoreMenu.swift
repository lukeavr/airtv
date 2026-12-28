import Foundation

/// Where the choices of More are, above the right end of the bottom bar, and which one a finger is on.
///
/// Points are measured from the top left of the bar, so everything above the bar has a negative `y`.
struct MoreMenu {
    /// From top to bottom. The last one is nearest to the bar, and so the shortest swipe away.
    var count: Int

    static let width = 210.0
    static let row = 50.0
    static let padding = 6.0
    /// Between the choices and the bar.
    static let gap = 8.0
    /// How far beside or above the choices a finger still counts.
    static let slack = 36.0

    enum Finger: Equatable {
        case bar
        case choice(Int)
        /// Above the choices. Letting go there chooses nothing.
        case away
    }

    func finger(x: Double, y: Double, barWidth: Double) -> Finger {
        let bottom = -(Self.gap + Self.padding)
        guard y < bottom, x > barWidth - Self.width - Self.slack else { return .bar }
        let above = (bottom - y) / Self.row
        guard above * Self.row < Double(count) * Self.row + Self.padding + Self.slack else { return .away }
        return .choice(count - 1 - min(Int(above), count - 1))
    }
}
