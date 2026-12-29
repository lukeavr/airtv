import Foundation

/// Which files belong to which titles, as an Apple TV gets it. It reads TorBox by itself and arranges the library with the same code, so it needs
/// only what was looked up and chosen by hand here. An LG TV gets a finished library instead, in `LibraryForTV`.
enum MatchesForTV {
    struct Part: Codable, Sendable {
        /// The version of this device's library.
        var version: String
        var part: Int
        var parts: Int
        var movieKey: String
        var entries: [String: Matches.Entry]
        var titles: [TitleSummary]
        /// Only in the last part.
        var listed: [TitleID: [ListedEpisode]]?
    }

    /// Titles are up to about 2 KB each, and one message can hold 1 MB.
    private static let partSize = 200

    static func parts(_ matches: Matches, version: String, movieKey: String) -> [Part] {
        let keys = matches.entries.keys.sorted()
        let count = max(1, (keys.count + partSize - 1) / partSize)
        return (0..<count).map { index in
            let some = keys.dropFirst(index * partSize).prefix(partSize)
            let entries = Dictionary(uniqueKeysWithValues: some.map { ($0, matches.entries[$0]!) })
            let titles = Set(entries.values.compactMap(\.title)).compactMap { matches.titles[$0] }
            return Part(
                version: version, part: index, parts: count, movieKey: movieKey, entries: entries, titles: titles,
                listed: index == count - 1 ? matches.listed : nil
            )
        }
    }
}
