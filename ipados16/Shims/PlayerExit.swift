import SwiftUI

/// Closes the player on the first tap. On the first iPad Pro it took several while a video played, although the other buttons answered.
@MainActor
enum PlayerExit {
    private static var askedAt: Date?

    /// A tap this close to the top left corner means the button there.
    static let corner: CGFloat = 96

    static func close(_ dismiss: DismissAction, by way: String = "button") {
        // A second tap while the first one is still being carried out.
        if let askedAt, Date.now.timeIntervalSince(askedAt) < 1.5 { return EventLog.shared.add("Player: close tapped again") }
        askedAt = .now
        EventLog.shared.add("Player: close tapped, \(way)")
        // Shows at once that the tap was seen, and leaves the processor to the page that comes back.
        PlayerModel.shared.pause()
        if let navigation = SharedPlayer.shared.navigation, navigation.watching != nil { navigation.watching = nil } else { dismiss() }
    }

    /// The player has left the screen.
    static func closed() {
        guard let askedAt else { return }
        EventLog.shared.add("Player: closed after \(String(format: "%.1f", Date.now.timeIntervalSince(askedAt))) s")
        self.askedAt = nil
    }
}
