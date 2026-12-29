import SwiftUI

/// The plain style for the symbols of the players and the remote. A frame around a button makes the room it takes up larger there, but on iPadOS 16
/// only the symbol itself took the touches. The rest went to the video behind it, which showed or hid the controls instead.
struct RoomyButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        var configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .contentShape(TouchRoom())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.5 : 1)
        }
    }

    /// Goes past the edges of a small label, and is the label itself where that is large, such as a row.
    private struct TouchRoom: Shape {
        func path(in space: CGRect) -> Path {
            let isSmall = space.width < 52 && space.height < 64
            return Path(isSmall ? space.insetBy(dx: (space.width - 52) / 2, dy: (space.height - 64) / 2) : space)
        }
    }
}
