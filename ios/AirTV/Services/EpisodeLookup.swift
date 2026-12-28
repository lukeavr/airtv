import Foundation

/// The next episode after one of a show, as The Movie Database lists it. The TV has the same rules in `moviedb.ts`.
enum EpisodeLookup {
    /// What the show lists after an episode. `.unknown` means The Movie Database could not be read, so the library decides.
    enum Result: Equatable, Sendable {
        case known(TitleCard.Place?)
        case unknown
    }

    /// The episode after `place`, without specials mixing with the seasons. `.unknown` when the show could not be read.
    static func nextResult(_ id: TitleID, _ place: TitleCard.Place, using titles: TitleStore) async -> Result {
        guard id.kind == .show else { return .known(nil) }
        guard let details = await titles.details(id) else { return .unknown }
        // The rest of this season comes first.
        guard let seasonEpisodes = await titles.episodeList(id, season: place.season) else { return .unknown }
        let same = seasonEpisodes.map(\.number).sorted()
        if let episode = same.first(where: { $0 > place.episode }) {
            return .known(TitleCard.Place(season: place.season, episode: episode))
        }
        // Specials do not come after the other seasons, and the other seasons do not come after specials.
        guard place.season != 0 else { return .known(nil) }
        let seasons = details.seasons.map(\.number).filter { $0 != 0 && $0 > place.season }.sorted()
        for season in seasons {
            guard let episodes = await titles.episodeList(id, season: season) else { return .unknown }
            if let episode = episodes.map(\.number).sorted().first { return .known(TitleCard.Place(season: season, episode: episode)) }
        }
        return .known(nil)
    }

    /// The next episode, using the shared title store.
    @MainActor
    static func nextResult(_ id: TitleID, _ place: TitleCard.Place) async -> Result {
        await nextResult(id, place, using: TitleStore.shared)
    }

    /// The episode after `place`, or nil when there is none or the show could not be read. Use `nextResult` to tell the two apart.
    static func next(_ id: TitleID, _ place: TitleCard.Place, using titles: TitleStore) async -> TitleCard.Place? {
        guard case .known(let next) = await nextResult(id, place, using: titles) else { return nil }
        return next
    }

    /// The first episode of a show.
    static func first(_ id: TitleID, using titles: TitleStore) async -> TitleCard.Place? {
        guard let details = await titles.details(id) else { return nil }
        let seasons = details.seasons.map(\.number).filter { $0 != 0 }.sorted()
        for season in seasons {
            if let first = await titles.episodeList(id, season: season)?.map(\.number).sorted().first {
                return TitleCard.Place(season: season, episode: first)
            }
        }
        return nil
    }
}
