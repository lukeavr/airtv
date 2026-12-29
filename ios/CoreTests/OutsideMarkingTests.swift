import Foundation
import Testing
@testable import AirTVCore

/// Marking what is not in TorBox.
@Suite struct OutsideMarkingTests {
    private static let today = "2026-12-29"

    private static func episode(_ number: Int, _ aired: String?) -> EpisodeDetails { .init(number: number, name: "", overview: "", aired: aired) }

    /// Two seasons and a special. The last episode is still to come, and one has no date.
    private static let lists: [Int: [EpisodeDetails]] = [
        0: [episode(1, "2025-01-01")],
        1: [episode(1, "2025-02-01"), episode(2, "2025-02-08")],
        2: [episode(1, "2026-12-29"), episode(2, "2026-12-30"), episode(3, nil)],
    ]

    private static func card(_ kind: Guess.Kind, files: [(Int, Int)] = []) -> TitleCard {
        let id = TitleID(kind, 7)
        let summary = TitleSummary(id: id, name: "Sea Life", originalName: "Sea Life", overview: "", genres: [], popularity: 1)
        var card = TitleCard(id: id.description, kind: kind, name: "Sea Life", summary: summary)
        card.entries = files.map { season, episode in
            let video = Video(id: .init(kind: .torrent, download: season, file: episode), title: "", fileName: "", size: 1, added: .now, folder: "", folderName: "")
            return .init(video: video, season: season, episodes: [episode])
        }
        return card
    }

    private static func marking(_ card: TitleCard, _ range: TitleCard.Range, _ positions: Positions = .init(), without: Int? = nil, canAsk: Bool = true) -> Marking {
        Marking(card, range, positions, seasons: [0, 1, 2], today: today, canAsk: canAsk) { $0 == without ? nil : lists[$0] }
    }

    private static func ids(_ marking: Marking, _ watched: Bool = true) -> [String] { marking.files(watched: watched).map(\.id.description) }

    private static func mark(_ videos: [Video], _ positions: inout Positions, watched: Bool = true, at time: Double) {
        for (index, video) in videos.enumerated() {
            positions.put(.init(file: video.id.description, title: "", folder: "", position: 0, duration: 0, watched: watched, changed: time + Double(index), device: "x"))
        }
    }

    @Test func aMovieWithoutAFile() {
        let movie = Self.card(.movie)
        var positions = Positions()
        let before = Self.marking(movie, .all, positions)
        #expect(before.offersWatched && !before.offersUnwatched && Self.ids(before) == ["link:14:0"])
        #expect(before.files(watched: true)[0].folderName == "Sea Life")
        Self.mark(before.files(watched: true), &positions, at: 1)
        let after = Self.marking(movie, .all, positions)
        #expect(!after.offersWatched && after.offersUnwatched && movie.isDone(positions))
        Self.mark(after.files(watched: false), &positions, watched: false, at: 9)
        #expect(!movie.isDone(positions) && Self.marking(movie, .all, positions).offersWatched)
    }

    @Test func aShowTakesWhatHasBeenShown() {
        let show = Self.card(.show)
        // No special, nothing that is still to come, and nothing without a date.
        #expect(Self.ids(Self.marking(show, .all)) == ["link:15:100001", "link:15:100002", "link:15:200001"])
        #expect(Self.ids(Self.marking(show, .season(1))) == ["link:15:100001", "link:15:100002"])
        #expect(Self.ids(Self.marking(show, .season(0))) == ["link:15:1"])
        #expect(Self.ids(Self.marking(show, .upTo(.init(season: 1, episode: 2)))) == ["link:15:100001", "link:15:100002"])
        // An episode can always be marked by itself.
        #expect(Self.ids(Self.marking(show, .place(.init(season: 2, episode: 3)))) == ["link:15:200003"])
    }

    @Test func filesInTorBoxKeepTheirOwnMarks() {
        let show = Self.card(.show, files: [(1, 2), (0, 5)])
        #expect(Self.ids(Self.marking(show, .all)) == ["link:15:100001", "torrent:1:2", "link:15:200001", "torrent:0:5"])
        #expect(Self.ids(Self.marking(show, .season(1))) == ["link:15:100001", "torrent:1:2"])
    }

    @Test func theTickOfAShowWithoutFiles() {
        let show = Self.card(.show)
        func isDone(_ positions: Positions, without: Int? = nil, today: String = Self.today) -> Bool? {
            show.isDone(positions, seasons: [0, 1, 2], today: today) { $0 == without ? nil : Self.lists[$0] }
        }
        var positions = Positions()
        #expect(isDone(positions, without: 1) == false, "nothing is marked, so no list is needed")
        Self.mark(Self.marking(show, .season(0)).files(watched: true), &positions, at: 1)
        #expect(isDone(positions, without: 1) == false, "a special does not count")
        Self.mark(Self.marking(show, .season(1)).files(watched: true), &positions, at: 10)
        #expect(isDone(positions) == false && isDone(positions, without: 1) == nil)
        #expect(show.hasLinkStarted(positions))
        Self.mark(Self.marking(show, .all, positions).files(watched: true), &positions, at: 20)
        #expect(isDone(positions) == true)
        #expect(isDone(positions, today: "2026-12-30") == false, "a new episode has come out")
        #expect(!Self.marking(show, .all, positions).offersWatched && Self.marking(show, .all, positions).offersUnwatched)
        var filter = TitleFilter()
        filter.state = .started
        #expect(filter.shows(show, positions) && !filter.shows(show, positions) { isDone(positions) == true && $0 == show })
        Self.mark(Self.marking(show, .all, positions).files(watched: false), &positions, watched: false, at: 40)
        #expect(isDone(positions) == false && !Self.marking(show, .all, positions).offersUnwatched)
    }

    @Test func aListThatIsMissing() {
        let show = Self.card(.show, files: [(1, 1)])
        var positions = Positions()
        #expect(!Self.marking(show, .all, without: 2).isWhole && Self.marking(show, .season(1), without: 2).isWhole)
        Self.mark(show.entries.map(\.video), &positions, at: 1)
        #expect(Self.marking(show, .all, positions, without: 1).offersWatched)
        // Without a key for The Movie Database, the files in TorBox are all there is.
        let offline = Marking(show, .all, positions, seasons: nil, today: Self.today, canAsk: false) { _ in nil }
        #expect(!offline.offersWatched && offline.offersUnwatched)
        #expect(!Marking(Self.card(.show), .all, .init(), seasons: nil, today: Self.today, canAsk: false) { _ in nil }.offersWatched)
    }

    @Test func upToHere() {
        let show = Self.card(.show)
        #expect(Self.marking(show, .place(.init(season: 1, episode: 1))).end == nil)
        #expect(Self.marking(show, .season(1)).end == nil && Self.marking(show, .season(0)).end == nil)
        // The first season has not been loaded, but it is there.
        #expect(Self.marking(show, .place(.init(season: 2, episode: 1)), without: 1).end == .init(season: 2, episode: 1))
        #expect(Self.marking(show, .season(2)).end == .init(season: 2, episode: 1))
        #expect(Self.marking(show, .season(2), without: 2).end?.season == 2)
    }

    @Test func aMarkWithoutAFileIsKept() {
        var positions = Positions()
        Self.mark(Self.marking(Self.card(.show), .season(1)).files(watched: true), &positions, at: 1)
        Self.mark([Video(linked: .init(.movie, 9), nil, name: "")], &positions, watched: false, at: 1)
        Self.mark(Self.card(.show, files: [(1, 1)]).entries.map(\.video), &positions, at: 1)
        positions.prune(existing: [], now: 200 * 24 * 60 * 60 * 1000)
        #expect(positions.records.keys.sorted() == ["link:15:100001", "link:15:100002"])
    }
}
