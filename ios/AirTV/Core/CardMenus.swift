import Foundation

// What the menus of a card need, on every device that shows them.

extension TitleCard {
    /// The show of a next episode that is in no library, with only what Trakt says about it.
    init(_ next: UpNextEpisode) {
        let summary = TitleSummary(id: next.title, name: next.name, originalName: next.name, overview: "", genres: [], backdrop: next.backdrop, popularity: 0)
        self.init(id: next.title.description, kind: .show, name: next.name, summary: summary)
    }

    /// Where the TorBox file list and the addon streams start for a card: a show's current or next episode, or nothing for a movie or a folder.
    func menuPlace(_ positions: Positions) -> Place? {
        kind == .show && !isCollection ? current(positions) : nil
    }

    /// Where this file of a movie or an episode carries on, whichever source was used before.
    func start(of file: FileID, season: Int?, episode: Int?, _ positions: Positions) -> Double {
        positions.start(of: file, record(season: season, episode: episode, positions))
    }

    /// What the menu calls marking this. `state` is `watched` or `unwatched`.
    func markName(_ range: Range, _ state: String) -> String {
        switch range {
        case .season(let season): "Mark \(season == 0 ? "specials" : "season \(season)") as \(state)"
        case .all: isCollection ? "Mark all as \(state)" : kind == .show ? "Mark show as \(state)" : "Mark as \(state)"
        case .place, .upTo: "Mark as \(state)"
        }
    }
}

/// What the Stremio Addons option opens: the addons' streams for a title or one of its episodes.
struct StremioChoice: Equatable, Hashable, Sendable {
    var title: TitleID
    var name: String
    var season: Int?
    var episode: Int?
    /// The addon whose stream is taken at once, when it has one.
    var provider: String? = nil

    /// The current episode of a show in the library. Without one, the addons pick the show's first episode.
    static func of(_ card: TitleCard?, place: TitleCard.Place?) -> StremioChoice? {
        guard let card, let id = card.summary?.id else { return nil }
        return StremioChoice(title: id, name: card.name, season: place?.season, episode: place?.episode)
    }

    /// A title that plays through an addon's own link.
    static func of(_ video: Video, name: String) -> StremioChoice? {
        video.id.linkedTitle.map { StremioChoice(title: $0, name: name, season: video.id.linkedPlace?.season, episode: video.id.linkedPlace?.episode) }
    }
}

/// How long a show's Specials have to be. A Special with no length counts as any length.
enum SpecialLength: String, CaseIterable, Identifiable, Sendable {
    case any, short, medium, long

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any length"
        case .short: "Under 30 min"
        case .medium: "30 to 60 min"
        case .long: "Over 60 min"
        }
    }

    func fits(_ minutes: Int?) -> Bool {
        guard let minutes else { return true }
        return switch self {
        case .any: true
        case .short: minutes < 30
        case .medium: minutes >= 30 && minutes <= 60
        case .long: minutes > 60
        }
    }
}
