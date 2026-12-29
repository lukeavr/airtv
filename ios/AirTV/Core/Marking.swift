import Foundation

/// Marks a title as watched, or a part of it, also what TorBox does not have. An episode or movie without a file has a record under the ID that
/// an addon's link to it has, so that it reaches the other devices and Trakt in the same way. The TV has the same rules in titles.ts.
///
/// The Movie Database says which episodes there are. Loading its lists is not done here: `seasons` and `episodes` are what is known so far.
struct Marking: Sendable {
    let range: TitleCard.Range
    /// The card, with an entry for each episode that has been shown on TV and is not in TorBox.
    let card: TitleCard
    /// Every list that the range needs is known. Without that, only a part of it can be marked.
    let isWhole: Bool
    private let seasons: [Int]
    private let positions: Positions

    /// `today` is a date such as 2020-03-01. `canAsk` is whether The Movie Database can be asked for lists that are not known.
    init(
        _ card: TitleCard, _ range: TitleCard.Range, _ positions: Positions, seasons: [Int]?, today: String, canAsk: Bool = true,
        episodes: (Int) -> [EpisodeDetails]?
    ) {
        (self.range, self.positions, self.seasons) = (range, positions, seasons ?? [])
        guard let title = card.ownTitle else {
            (self.card, isWhole) = (card, true)
            return
        }
        guard title.kind == .show else {
            (self.card, isWhole) = (card.entries.isEmpty ? card.adding([nil]) : card, true)
            return
        }
        var places = Set(card.linkedPlaces(positions) { $0.watched || $0.position > 0 })
        if case .place(let place) = range { places.insert(place) }
        let wanted = Self.seasons(for: range, of: seasons)
        var isWhole = wanted != nil
        for season in wanted ?? [] {
            if let all = episodes(season) { places.formUnion(Self.aired(all, season: season, today: today)) } else { isWhole = false }
        }
        places.subtract(card.places)
        self.card = card.adding(places.sorted { ($0.season, $0.episode) < ($1.season, $1.episode) })
        self.isWhole = isWhole || !canAsk
    }

    /// The seasons whose episodes have to be known. Nil when the show's seasons are not known, and they are needed.
    static func seasons(for range: TitleCard.Range, of all: [Int]?) -> [Int]? {
        switch range {
        case .place: []
        // Specials only count with their own season.
        case .all: all?.filter { $0 > 0 }
        // A season that only TorBox knows has no list.
        case .season(let season): all.map { $0.contains(season) ? [season] : [] } ?? [season]
        case .upTo(let end): end.season == 0 ? [0] : all?.filter { $0 > 0 && $0 <= end.season }
        }
    }

    /// The episodes that have been shown. One without a date can only be marked by itself.
    static func aired(_ episodes: [EpisodeDetails], season: Int, today: String) -> [TitleCard.Place] {
        episodes.filter { $0.aired.map { $0 <= today } ?? false }.map { .init(season: season, episode: $0.number) }
    }

    var isWatched: Bool { card.isWatched(range, positions) }
    /// Whether the menu has Mark as watched.
    var offersWatched: Bool { isWhole ? !isWatched && !files(watched: true).isEmpty : true }
    var offersUnwatched: Bool { card.hasStarted(range, positions) }

    /// The last episode of the range, when there are others before it.
    var end: TitleCard.Place? {
        guard card.kind == .show, !card.isCollection else { return nil }
        let end: TitleCard.Place? = switch range {
        case .season(let season): .init(season: season, episode: card.episodes(in: season).last ?? .max)
        case .place(let place): place
        case .all, .upTo: nil
        }
        if let end, end.season > 0, seasons.contains(where: { $0 > 0 && $0 < end.season }) { return end }
        return card.end(of: range)
    }

    /// The videos to mark, in this order.
    func files(watched: Bool) -> [Video] { card.files(toMark: range, watched: watched, positions) }
}

extension Video {
    /// A movie or an episode by its place only, as for an addon's link.
    init(linked title: TitleID, _ place: TitleCard.Place?, name: String) {
        let id = FileID(linked: title, place)
        let text = place.map { "\(name), S\($0.season) E\($0.episode)" } ?? name
        self.init(id: id, title: text, fileName: text, size: 0, added: .distantPast, folder: "link:\(id.download)", folderName: name)
    }
}

extension TitleCard {
    /// The title in The Movie Database, unless the card has seasons of other years, which are not the show that was found.
    var ownTitle: TitleID? {
        guard let title = summary?.id, id == title.description, !isCollection, title.kind == kind else { return nil }
        return title
    }

    /// The card can be marked: it has files, or The Movie Database knows it.
    var canMark: Bool { !entries.isEmpty || ownTitle != nil }

    fileprivate func adding(_ places: [Place?]) -> TitleCard {
        guard let title = ownTitle, !places.isEmpty else { return self }
        var card = self
        card.entries += places.map { .init(video: Video(linked: title, $0, name: name), season: $0?.season, episodes: $0.map { [$0.episode] } ?? []) }
        return card
    }

    /// The episodes with a record that has no file in TorBox behind it.
    fileprivate func linkedPlaces(_ positions: Positions, where matches: (PositionRecord) -> Bool) -> [Place] {
        guard let title = ownTitle, title.kind == .show else { return [] }
        let show = FileID(linked: title, nil).download
        return (positions.linkedFiles[show] ?? []).compactMap { file in
            let id = FileID(kind: .link, download: show, file: file)
            return positions[id].map(matches) == true ? id.linkedPlace : nil
        }
    }

    /// Some of the title was watched or started without a file in TorBox.
    func hasLinkStarted(_ positions: Positions) -> Bool {
        guard let title = ownTitle else { return false }
        let known = { (record: PositionRecord) in record.watched || record.position >= 1 }
        return title.kind == .show ? !linkedPlaces(positions, where: known).isEmpty : positions[FileID(linked: title, nil)].map(known) ?? false
    }

    /// For a show without files, whether every episode has been watched that has been shown, except for specials. A card with files goes by those.
    /// Nil when a list is needed that is not known yet.
    func isDone(_ positions: Positions, seasons: [Int]?, today: String, episodes: (Int) -> [EpisodeDetails]?) -> Bool? {
        guard entries.isEmpty, let title = ownTitle, title.kind == .show else { return isDone(positions) }
        // Most shows have no record at all, and need no list.
        guard linkedPlaces(positions, where: \.watched).contains(where: { $0.season > 0 }) else { return false }
        guard let wanted = Marking.seasons(for: .all, of: seasons) else { return nil }
        var count = 0
        for season in wanted {
            guard let all = episodes(season) else { return nil }
            for place in Marking.aired(all, season: season, today: today) {
                guard positions[FileID(linked: title, place)]?.watched == true else { return false }
                count += 1
            }
        }
        return count > 0
    }
}
