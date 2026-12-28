import Testing
@testable import AirTVCore

struct MoreMenuTests {
    private let menu = MoreMenu(count: 3)
    private func finger(_ x: Double, _ y: Double) -> MoreMenu.Finger { menu.finger(x: x, y: y, barWidth: 360) }

    @Test func theLastChoiceIsNearestToTheBar() {
        #expect(finger(320, 30) == .bar)
        #expect(finger(320, -10) == .bar)
        #expect(finger(320, -20) == .choice(2))
        #expect(finger(320, -70) == .choice(1))
        #expect(finger(320, -120) == .choice(0))
    }

    @Test func aFingerThatGoesTooFarChoosesNothing() {
        #expect(finger(320, -180) == .choice(0))
        #expect(finger(320, -260) == .away)
        #expect(finger(390, -20) == .choice(2))
        #expect(finger(60, -20) == .bar)
    }
}
