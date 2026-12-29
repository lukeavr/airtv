import Foundation

/// Titles that play through an addon's own link: `link:<number × 2, plus 1 for a show>:<season × 100000 + episode>`.
/// Another stream of the same title has the same ID, so it carries on from the same place. `shared/streams.ts` has the same rule.
extension FileID {
    private static let episodes = 100_000

    init(linked title: TitleID, _ place: TitleCard.Place?) {
        let isShow = title.kind == .show
        self.init(
            kind: .link, download: title.number * 2 + (isShow ? 1 : 0),
            file: isShow ? (place?.season ?? 0) * Self.episodes + (place?.episode ?? 0) : 0
        )
    }

    /// The title that the ID says. Nil for a file in TorBox.
    var linkedTitle: TitleID? { kind == .link ? TitleID(download % 2 == 1 ? .show : .movie, download / 2) : nil }

    var linkedPlace: TitleCard.Place? {
        kind == .link && download % 2 == 1 ? .init(season: file / Self.episodes, episode: file % Self.episodes) : nil
    }
}
