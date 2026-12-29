import Foundation

/// Another TV than the main one, chosen by hand. It is used while AirTV is on screen and for a while after that. Then this device goes back
/// to its main TV by itself.
struct TVChoice: Codable, Equatable, Sendable {
    var id: String
    var until: Date

    private static let life = 60.0 * 60
    /// A video that plays there keeps its remote here for as long as a long movie.
    private static let lifeWhilePlaying = 4 * 60.0 * 60

    init(_ id: String, isPlaying: Bool = false, now: Date = .now) {
        self.id = id
        until = now.addingTimeInterval(isPlaying ? Self.lifeWhilePlaying : Self.life)
    }

    /// The TV to use, from all paired TVs. The main one comes first.
    static func inUse(_ choice: TVChoice?, of paired: [String], now: Date = .now) -> String? {
        if let choice, choice.until > now, paired.contains(choice.id) { return choice.id }
        return paired.first
    }
}

/// The videos that this device sent to a TV that is not its main one. Watch history stays apart from such a TV, except for these: what was
/// started here has to be left at the right place here too.
struct SentVideos: Codable, Equatable, Sendable {
    private(set) var files: [String] = []

    private static let kept = 30

    func contains(_ file: String?) -> Bool { file.map(files.contains) ?? false }

    mutating func add(_ file: String) {
        files.removeAll { $0 == file }
        files = (files + [file]).suffix(Self.kept)
    }

    /// The TV went on with the next episode of a video that was sent there.
    mutating func follow(from old: String?, to new: String?) {
        guard let new, old != new, contains(old) else { return }
        add(new)
    }
}
