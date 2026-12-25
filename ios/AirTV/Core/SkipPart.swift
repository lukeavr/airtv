import Foundation

/// A part of a video that can be skipped. TheIntroDB supplies the times. The TV has the same rules in skips.ts.
struct SkipPart: Equatable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable { case recap, intro, preview, credits }

    var kind: Kind
    /// Seconds.
    var start: Double
    var end: Double
    /// Nothing comes after it.
    var isLast: Bool

    /// Shorter parts are not worth a button.
    private static let shortest = 5.0
    /// The button goes away just before the part ends by itself.
    private static let tail = 2.0
    /// What is left after the credits is only the end of the file.
    private static let ending = 15.0

    static func path(for item: TraktItem, duration: Double) -> (path: String, items: [String: String]) {
        var items = ["tmdb_id": String(item.title.number), "duration_ms": String(Int(duration * 1000))]
        if let place = item.place { (items["season"], items["episode"]) = (String(place.season), String(place.episode)) }
        return ("v4/media", items)
    }

    private struct Times: Decodable {
        var start_ms: Double?
        var end_ms: Double?
    }

    /// A missing start is the start of the video, and a missing end is its end.
    static func read(_ data: Data, duration: Double) -> [SkipPart] {
        guard duration > 0, let all = try? JSONDecoder().decode([String: Lossy<[Lossy<Times>]>].self, from: data) else { return [] }
        return Kind.allCases.flatMap { kind in
            (all[kind.rawValue]?.value ?? []).compactMap(\.value).compactMap { times in
                guard times.start_ms != nil || times.end_ms != nil else { return nil }
                let (start, end) = (max(0, (times.start_ms ?? 0) / 1000), min(duration, times.end_ms.map { $0 / 1000 } ?? duration))
                guard end - start >= shortest else { return nil }
                return SkipPart(kind: kind, start: start, end: end, isLast: end > duration - ending)
            }
        }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// The part that plays at this moment.
    static func current(_ parts: [SkipPart], at position: Double) -> SkipPart? {
        parts.last { $0.start <= position && position < $0.end - tail }
    }

    /// What can follow this video.
    enum Next { case nothing, video, episode }

    /// The credits of an episode lead to the next one. Otherwise the next video comes only when nothing is left of this one.
    func leads(to next: Next) -> Bool { next != .nothing && (isLast || kind == .credits && next == .episode) }

    /// What the button says.
    func label(before next: Next) -> String? {
        if leads(to: next) { return next == .episode ? "Next episode" : "Play next" }
        if isLast { return nil }
        switch kind {
        case .recap: return "Skip recap"
        case .intro: return "Skip intro"
        case .preview: return "Skip preview"
        case .credits: return "Skip credits"
        }
    }
}
