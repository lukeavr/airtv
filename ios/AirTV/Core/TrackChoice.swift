import Foundation

/// A track as the person knows it. It is remembered for a folder, because the numbers can differ between files.
struct TrackMemory: Codable, Equatable, Sendable {
    var language: String
    var name: String
}

/// What was chosen by hand in a folder. Nothing is remembered until then.
struct FolderTracks: Codable, Equatable, Sendable {
    enum Subtitles: Codable, Equatable, Sendable {
        case off
        case track(TrackMemory)
    }

    var audio: TrackMemory?
    var subtitles: Subtitles?
}

enum TrackChoice {
    /// The place of the best match: same language and name, then same language.
    static func match(_ wanted: TrackMemory, in tracks: [TrackMemory]) -> Int? {
        tracks.firstIndex { same($0.language, wanted.language) && $0.name == wanted.name }
            ?? tracks.firstIndex { !wanted.language.isEmpty && same($0.language, wanted.language) }
    }

    /// Whether two codes name the same language, such as `en`, `eng` and `en-GB`.
    static func same(_ first: String, _ second: String) -> Bool { short(first) == short(second) }

    /// Whether a track is in English, or could be because it does not say.
    static func isEnglish(_ code: String) -> Bool { code.isEmpty || code == "und" || same(code, "en") }

    static func short(_ code: String) -> String {
        let start = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return Locale.Language(identifier: start).languageCode?.identifier(.alpha2) ?? start
    }

    static func name(of code: String) -> String? {
        guard !code.isEmpty, code != "und" else { return nil }
        return Locale(identifier: "en_ZA").localizedString(forLanguageCode: short(code)) ?? code
    }
}
