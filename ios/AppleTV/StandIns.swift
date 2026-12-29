import AVFoundation
import SwiftUI

// What the iPad app has and an Apple TV does not, for the code that both apps share.

/// The iPad's controls for its paired TV, in Control Centre.
@MainActor
final class TVControls {
    static let shared = TVControls()
    let isOn = false
    func update() {}
}

/// The iPad's small window over other apps.
@MainActor
final class PictureInPicture {
    let isActive = false
    let opensOnLeaving = false
    var closed: () -> Void = {}
    var skipped: (Double) -> Void = { _ in }

    init(player: PlayerModel, layer: AVSampleBufferDisplayLayer) {}

    func start() {}
    func stop() {}
    func update() {}
}

/// The accent and wallpaper that a paired device of the profile sent last. They are chosen there.
@MainActor
@Observable
final class Appearance {
    /// The one of the profile on the screen.
    static var shared: Appearance { Homes.shared.current.appearance }

    private var look: Message.Look
    private(set) var accent = Color.clear
    /// Text on the accent.
    private(set) var onAccent = Color.clear
    /// Nil for the plain background.
    private(set) var picture: UIImage?

    @ObservationIgnored private let file: SavedFile<Message.Look>
    private static let plain = Message.Look(accent: "#FFB020", onAccent: "#1D1400", picture: "", art: true, changed: 0)

    init(_ home: Home) {
        file = home.file("look")
        look = file.load() ?? Self.plain
        apply()
    }

    /// Whether a title's page continues its picture as a frosted background.
    var showsArt: Bool { look.art }
    /// Milliseconds since 1970, or 0.
    var changed: Double { look.changed }

    /// Takes the look of a device, unless another device's look was changed later.
    func take(_ new: Message.Look) {
        guard new.changed > look.changed, Self.colour(new.accent) != nil, Self.colour(new.onAccent) != nil else { return }
        look = new
        file.save(new)
        apply()
    }

    func reset() {
        look = Self.plain
        file.delete()
        apply()
    }

    private func apply() {
        accent = Self.colour(look.accent) ?? .orange
        onAccent = Self.colour(look.onAccent) ?? .black
        picture = Data(base64Encoded: look.picture).flatMap { UIImage(data: $0) }
    }

    /// Reads a colour such as `#FFB020`.
    static func colour(_ text: String) -> Color? {
        guard text.count == 7, text.first == "#", let value = Int(text.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

extension Color {
    @MainActor static var accentFill: Color { Appearance.shared.accent }
    @MainActor static var accentLine: Color { Appearance.shared.accent }
    @MainActor static var onAccent: Color { Appearance.shared.onAccent }
}
