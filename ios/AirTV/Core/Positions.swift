import Foundation

/// How far a video has been watched. The TV keeps the same records.
struct PositionRecord: Codable, Equatable, Sendable {
    var file: String
    var title: String
    var folder: String
    /// Seconds.
    var position: Double
    var duration: Double
    var watched: Bool
    /// Marked as watched by hand, so Trakt gets a play at `changed` even if it has an older one.
    var marked: Bool?
    /// The next episode to watch after a Trakt play of the one before it. AirTV's own record of it is not a play.
    var next: Bool?
    /// Milliseconds since 1970.
    var changed: Double
    var device: String

    var timeLeft: Double { max(0, duration - position) }
    var share: Double { duration > 0 ? min(1, position / duration) : 0 }
}

/// Watch positions. The newest change to each file wins, whichever device made it.
struct Positions: Codable, Equatable, Sendable {
    private(set) var records: [String: PositionRecord] = [:]
    /// The titles that were played through an addon's own link, as their file IDs say them. It saves looking every episode up.
    private(set) var linked: Set<Int> = []
    /// The movie or the episodes of each of them, as the second number of the file ID.
    private(set) var linkedFiles: [Int: Set<Int>] = [:]

    static let watchedShare = 0.9
    private static let continueAfter = 60.0
    static let continueLimit = 20
    private static let keepMissingFor = 90 * 24 * 60 * 60 * 1000.0

    /// How far back another source of the same movie or episode starts, because its opening can have another length.
    static let otherSource = 10.0

    init() {}

    private enum CodingKeys: CodingKey { case records }

    init(from decoder: Decoder) throws {
        records = try decoder.container(keyedBy: CodingKeys.self).decode([String: PositionRecord].self, forKey: .records)
        for file in records.keys { note(file) }
    }

    static func == (first: Positions, second: Positions) -> Bool { first.records == second.records }

    private mutating func note(_ file: String) {
        guard file.hasPrefix("link:"), let id = FileID(file) else { return }
        linked.insert(id.download)
        linkedFiles[id.download, default: []].insert(id.file)
    }

    subscript(id: FileID) -> PositionRecord? { records[id.description] }

    func newest(of files: some Sequence<FileID>) -> PositionRecord? { files.compactMap { self[$0] }.max { $0.changed < $1.changed } }

    /// Where playing starts: the place where the movie or episode was left, or the beginning when it has been watched. `others` are the
    /// other sources of the same one. The TV has the same rule in positions.ts.
    func start(of id: FileID, or others: some Sequence<FileID>) -> Double { start(of: id, newest(of: [id] + Array(others))) }

    func start(of id: FileID, _ record: PositionRecord?) -> Double {
        guard let record, !record.watched else { return 0 }
        return record.file == id.description ? record.position : max(0, record.position - Self.otherSource)
    }

    /// Returns whether the record was newer than the one already held.
    @discardableResult
    mutating func put(_ record: PositionRecord) -> Bool {
        if let old = records[record.file], old.changed >= record.changed { return false }
        records[record.file] = record
        note(record.file)
        return true
    }

    /// What was started and not finished, the newest first, without the next episodes that AirTV worked out itself.
    var started: [PositionRecord] {
        records.values.filter { !$0.watched && $0.position >= Self.continueAfter }.sorted { $0.changed > $1.changed }
    }

    var continueWatching: [PositionRecord] {
        let started = records.values.filter { !$0.watched && ($0.position >= Self.continueAfter || $0.next == true) }
        return Array(started.sorted { $0.changed > $1.changed }.prefix(Self.continueLimit))
    }

    func changed(since time: Double) -> [PositionRecord] {
        records.values.filter { $0.changed > time }.sorted { $0.changed > $1.changed }
    }

    /// Files that have left TorBox keep their position for 90 days. Titles that never had a file there keep their watched mark.
    mutating func prune(existing: Set<String>, now: Double) {
        records = records.filter { $0.value.watched && $0.key.hasPrefix("link:") || existing.contains($0.key) || now - $0.value.changed < Self.keepMissingFor }
    }
}
