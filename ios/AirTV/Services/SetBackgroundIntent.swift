import AppIntents

/// Set AirTV Background, in Shortcuts. It can follow Get Wallpaper in a daily automation.
struct SetBackgroundIntent: AppIntent {
    static let title: LocalizedStringResource = "Set AirTV Background"
    static let description = IntentDescription("Uses an image as AirTV's background. Add it after Get Wallpaper, Select Photos or any action that gives an image.")

    @Parameter(
        title: "Image", description: "If there are several, the first is used.",
        supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var images: [IntentFile]

    static var parameterSummary: some ParameterSummary { Summary("Set AirTV's background to \(\.$images)") }

    enum Problem: Error, CustomLocalizedStringResourceConvertible {
        case noImage

        var localizedStringResource: LocalizedStringResource { "That image couldn't be used. Try another one." }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let file = images.first else { throw Problem.noImage }
        do { try await Appearance.shared.setWallpaperFromShortcut(file.data) } catch { throw Problem.noImage }
        return .result()
    }
}

struct AirTVShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SetBackgroundIntent(), phrases: ["Set the \(.applicationName) background"], shortTitle: "Set Background", systemImageName: "photo.fill")
    }
}
