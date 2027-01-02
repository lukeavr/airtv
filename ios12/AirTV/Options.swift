import Foundation

/// Choices kept between launches, with the names that they have in the main app.
enum Options {
    private static let store = UserDefaults.standard

    static var audioLanguage: String {
        get { store.string(forKey: "audioLanguage") ?? "en" }
        set { store.set(newValue, forKey: "audioLanguage") }
    }
    /// Empty when subtitles are off.
    static var subtitleLanguage: String {
        get { store.string(forKey: "subtitleLanguage") ?? "" }
        set { store.set(newValue, forKey: "subtitleLanguage") }
    }
    static var showHidden: Bool {
        get { store.bool(forKey: "showHidden") }
        set { store.set(newValue, forKey: "showHidden") }
    }
    static var sort: SortOrder {
        get { SortOrder(rawValue: store.string(forKey: "sort") ?? "") ?? .name }
        set { store.set(newValue.rawValue, forKey: "sort") }
    }
    static var source: LibrarySource {
        get { LibrarySource(rawValue: store.string(forKey: "librarySource") ?? "") ?? .torBox }
        set { store.set(newValue.rawValue, forKey: "librarySource") }
    }
    /// Movies or shows only, or nil for both.
    static var kind: Guess.Kind? {
        get { store.string(forKey: "kind").flatMap(Guess.Kind.init) }
        set { store.set(newValue?.rawValue, forKey: "kind") }
    }
    /// iOS 12 has no dark mode of its own.
    static var isDark: Bool {
        get { store.object(forKey: "dark") as? Bool ?? true }
        set { store.set(newValue, forKey: "dark") }
    }
    static var accent: String {
        get { store.string(forKey: "accent") ?? "amber" }
        set { store.set(newValue, forKey: "accent") }
    }

    /// How much the wallpaper is blurred and tinted.
    static var frost: FrostLevel {
        get { FrostLevel(rawValue: store.string(forKey: "frost") ?? "") ?? .standard }
        set { store.set(newValue.rawValue, forKey: "frost") }
    }

    static func reset() {
        for key in ["audioLanguage", "subtitleLanguage", "showHidden", "sort", "librarySource", "kind", "dark", "accent", "frost"] { store.removeObject(forKey: key) }
    }

    static let languages = ["en", "af", "ar", "zh", "cs", "da", "nl", "fi", "fr", "de", "el", "he", "hi", "hu", "id", "it", "ja", "ko", "no", "pl", "pt", "ro", "ru", "es", "sv", "th", "tr", "uk", "vi", "xh", "zu"]
}
