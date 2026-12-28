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

    static let watchedShare = 0.9
    private static let continueAfter = 60.0
    static let continueLimit = 20
    private static let keepMissingFor = 90 * 24 * 60 * 60 * 1000.0

    subscript(id: FileID) -> PositionRecord? { records[id.description] }

    /// Where playing starts: the saved place, or the beginning of a video that has been watched.
    func start(of id: FileID) -> Double {
        guard let record = self[id], !record.watched else { return 0 }
        return record.position
    }

    /// Returns whether the record was newer than the one already held.
    @discardableResult
    mutating func put(_ record: PositionRecord) -> Bool {
        if let old = records[record.file], old.changed >= record.changed { return false }
        records[record.file] = record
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

    /// Files that have left TorBox keep their position for 90 days.
    mutating func prune(existing: Set<String>, now: Double) {
        records = records.filter { existing.contains($0.key) || now - $0.value.changed < Self.keepMissingFor }
    }
}
