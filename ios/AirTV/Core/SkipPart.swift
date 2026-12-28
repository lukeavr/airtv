import Foundation

/// A part of a video that can be skipped. TheIntroDB supplies the times. The TV has the same rules in skips.ts.
struct SkipPart: Equatable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case recap, intro, preview, credits

        /// What the list of skip times calls it.
        var title: String {
            switch self {
            case .recap: return "Recap"
            case .intro: return "Intro"
            case .preview: return "Preview"
            case .credits: return "Credits"
            }
        }
    }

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

    /// What The Movie Database says about the next episode of a show.
    enum NextEpisode: Equatable, Sendable {
        /// It lists an episode after this one.
        case yes
        /// This is the last episode it lists.
        case no
        /// It could not be read, so the library says what comes next.
        case unknown
    }

    /// What the button does.
    enum Action: Equatable, Sendable {
        /// Goes to the end of this part.
        case skip
        /// Plays the next episode, from The Movie Database's list when it has one.
        case nextEpisode
        /// Plays the next video in the folder.
        case nextVideo
    }

    /// The credits of an episode lead to the next one only when The Movie Database says there is one. Without that answer the
    /// next episode the library has counts as before. Otherwise the next video comes only when nothing is left of this one.
    /// An episode's credits are never hidden.
    func action(before next: Next, isEpisode: Bool = false, nextEpisode: NextEpisode = .unknown) -> Action? {
        if isEpisode, kind == .credits {
            switch nextEpisode {
            case .yes: return .nextEpisode
            case .no: return .skip
            case .unknown:
                if next == .episode { return .nextEpisode }
                if isLast, next != .nothing { return .nextVideo }
                return .skip
            }
        }
        if next != .nothing, isLast || (kind == .credits && next == .episode) {
            return next == .episode ? .nextEpisode : .nextVideo
        }
        return isLast ? nil : .skip
    }

    /// Whether the button goes to what comes next instead of the end of the part.
    func leads(to next: Next, isEpisode: Bool = false, nextEpisode: NextEpisode = .unknown) -> Bool {
        guard let action = action(before: next, isEpisode: isEpisode, nextEpisode: nextEpisode) else { return false }
        return action != .skip
    }

    /// What the button says.
    func label(before next: Next, isEpisode: Bool = false, nextEpisode: NextEpisode = .unknown) -> String? {
        switch action(before: next, isEpisode: isEpisode, nextEpisode: nextEpisode) {
        case .some(.nextEpisode): return "Next episode"
        case .some(.nextVideo): return "Play next"
        case .some(.skip):
            switch kind {
            case .recap: return "Skip recap"
            case .intro: return "Skip intro"
            case .preview: return "Skip preview"
            case .credits: return "Skip credits"
            }
        case .none: return nil
        }
    }
}
