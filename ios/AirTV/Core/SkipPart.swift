import Foundation

/// A named place in a video, from the file itself.
struct VideoChapter: Equatable, Sendable {
    /// Seconds.
    var start: Double
    var title: String
}

/// A part of a video that can be skipped. The names of the video's chapters, TheIntroDB, SkipDB and IntroDB supply the times.
/// The TV has the same rules in skips.ts.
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

        /// What SkipDB and IntroDB call it.
        fileprivate var otherName: String { self == .credits ? "outro" : rawValue }

        /// Seconds. A longer chapter is a scene that only sounds like one of these.
        fileprivate var longest: Double {
            switch self {
            case .recap, .preview: return 300
            case .intro: return 180
            case .credits: return 900
            }
        }

        /// What the chapters are called.
        fileprivate var names: String {
            switch self {
            case .recap: return "^(recap|previously( on .*)?|(the )?story so far)$"
            case .intro: return "^(intro(duction)?|op(ening)?( \\d+)?|((opening|main|title) )(credits|titles?|theme|song|sequence)|(theme|title)( song| sequence)?)$"
            case .preview: return "^(preview|next time( on .*)?|next episode( preview)?)$"
            case .credits: return "^((the )?((end|ending|closing|final) )?credits|end titles?|outro|ed( \\d+)?|(ending|closing)( theme| song)?)$"
            }
        }
    }

    /// Where the times come from, best first. The chapters belong to this very file, and IntroDB does not know which length its times are for.
    enum Source: String, CaseIterable, Sendable {
        case chapters = "chapters", theIntroDB = "TheIntroDB", skipDB = "SkipDB", introDB = "IntroDB"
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

    /// The address to ask at SkipDB or IntroDB. Nil when it cannot have the title: IntroDB has no specials.
    static func address(at source: Source, imdb: String, place: TitleCard.Place?, duration: Double) -> URL? {
        var items = ["imdb_id": imdb]
        if let place { (items["season"], items["episode"]) = (String(place.season), String(place.episode)) }
        let base: String
        switch source {
        case .skipDB:
            base = "https://api.skipdb.tv/api/segments"
            items["duration"] = String(Int(duration.rounded()))
        case .introDB:
            if place?.season == 0 { return nil }
            base = "https://api.introdb.app/segments"
            if place == nil { items["is_movie"] = "true" }
        case .chapters, .theIntroDB:
            return nil
        }
        return URL(string: base)?.appending(queryItems: items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
    }

    private struct Times: Decodable {
        var start_ms: Double?
        var end_ms: Double?
        /// How well the length fits, from SkipDB.
        var match: String?

        func part(_ kind: Kind, duration: Double) -> SkipPart? {
            guard start_ms != nil || end_ms != nil else { return nil }
            let (start, end) = (max(0, (start_ms ?? 0) / 1000), min(duration, end_ms.map { $0 / 1000 } ?? duration))
            guard end - start >= shortest else { return nil }
            return SkipPart(kind: kind, start: start, end: end, isLast: end > duration - ending)
        }
    }

    /// A missing start is the start of the video, and a missing end is its end.
    static func read(_ data: Data, duration: Double) -> [SkipPart] {
        guard duration > 0, let all = try? JSONDecoder().decode([String: Lossy<[Lossy<Times>]>].self, from: data) else { return [] }
        return Kind.allCases.flatMap { kind in
            (all[kind.rawValue]?.value ?? []).compactMap(\.value).compactMap { $0.part(kind, duration: duration) }
        }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// SkipDB compares the length itself, and says when its times are for another cut.
    static func readSkipDB(_ data: Data, duration: Double) -> [SkipPart] {
        struct Reply: Decodable { var segments: [String: Lossy<Times>] }
        guard duration > 0, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return [] }
        return Kind.allCases.compactMap { kind in
            guard let times = reply.segments[kind.otherName]?.value, times.match != "out-of-range" else { return nil }
            return times.part(kind, duration: duration)
        }
    }

    /// IntroDB does not know the length. Times that end after the video are for another cut.
    static func readIntroDB(_ data: Data, duration: Double) -> [SkipPart] {
        guard duration > 0, let reply = try? JSONDecoder().decode([String: Lossy<Times>].self, from: data) else { return [] }
        return Kind.allCases.compactMap { kind in
            guard let times = reply[kind.otherName]?.value, (times.end_ms ?? 0) <= (duration + ending) * 1000 else { return nil }
            return times.part(kind, duration: duration)
        }
    }

    /// The parts that the names of the chapters give away. Each chapter ends where the next one starts.
    /// A movie's first scene is often called "Opening", so only its credits count.
    static func read(_ chapters: [VideoChapter], duration: Double, isEpisode: Bool) -> [SkipPart] {
        guard duration > 0 else { return [] }
        let all = chapters.sorted { $0.start < $1.start }
        return all.enumerated().compactMap { index, chapter in
            let name = plainName(chapter.title)
            guard let kind = Kind.allCases.first(where: { matches(name, $0.names) }),
                  isEpisode || (kind == .credits && matches(name, "credits|titles?$|^outro$")) else { return nil }
            let end = index + 1 < all.count ? all[index + 1].start : duration
            guard end - chapter.start <= kind.longest, kind != .credits || chapter.start >= duration / 2 else { return nil }
            return Times(start_ms: chapter.start * 1000, end_ms: end * 1000).part(kind, duration: duration)
        }
    }

    /// "opening credits" for "03. Opening Credits", and "intro" for "Intro Start".
    private static func plainName(_ title: String) -> String {
        title.lowercased()
            .replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^(chapter )?\\d+ (?=\\D)", with: "", options: .regularExpression)
            .replacingOccurrences(of: " start$", with: "", options: .regularExpression)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// Takes each kind from the first source that has it, and says which one that was.
    static func combine(_ sources: [(source: Source, parts: [SkipPart])]) -> [(part: SkipPart, source: Source)] {
        var chosen: [(part: SkipPart, source: Source)] = []
        for (source, parts) in sources {
            let before = chosen
            for part in parts {
                // The same moment under another name is a mistake in one of them, and the better source wins.
                let isTaken = before.contains { other, _ in
                    let shared = min(part.end, other.end) - max(part.start, other.start)
                    return other.kind == part.kind || shared > min(part.end - part.start, other.end - other.start) / 2
                }
                if !isTaken { chosen.append((part, source)) }
            }
        }
        return chosen.sorted { ($0.part.start, $0.part.end) < ($1.part.start, $1.part.end) }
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
