import Foundation
import Testing
@testable import AirTVCore

@Suite struct SkipTests {
    private static let reply = Data(#"""
    {"tvdb_id":1,"type":"tv","season":1,"episode":2,"recap":[{"start_ms":null,"end_ms":30000}],"intro":[{"start_ms":314499,"end_ms":331126}],
     "credits":[{"start_ms":2700000,"end_ms":null},"odd"],"preview":[{"start_ms":100000,"end_ms":101000}]}
    """#.utf8)

    @Test func times() {
        let parts = SkipPart.read(Self.reply, duration: 2800)
        #expect(parts.map(\.kind) == [.recap, .intro, .credits])
        #expect(parts[0].start == 0 && parts[2].end == 2800)
        #expect(SkipPart.current(parts, at: 10)?.label(before: .nothing) == "Skip recap")
        #expect(SkipPart.current(parts, at: 29) == nil)
        #expect(SkipPart.current(parts, at: 320)?.label(before: .episode) == "Skip intro")
        // Nothing comes after these credits.
        let credits = SkipPart.current(parts, at: 2750)
        #expect(credits?.label(before: .video) == "Play next" && credits?.label(before: .episode) == "Next episode" && credits?.label(before: .nothing) == nil)
        // Something comes after these, which a movie still shows.
        let early = SkipPart(kind: .credits, start: 2700, end: 2760, isLast: false)
        #expect(early.label(before: .video) == "Skip credits" && early.label(before: .episode) == "Next episode" && early.label(before: .nothing) == "Skip credits")
        #expect(SkipPart.read(Data("no".utf8), duration: 2800).isEmpty && SkipPart.read(Self.reply, duration: 0).isEmpty)
    }

    @Test func episodeCredits() {
        let last = SkipPart(kind: .credits, start: 2700, end: 2800, isLast: true)
        let early = SkipPart(kind: .credits, start: 2700, end: 2760, isLast: false)
        // The Movie Database lists a next episode, so the credits go to it even when the library has none.
        #expect(last.label(before: .nothing, isEpisode: true, nextEpisode: .yes) == "Next episode")
        #expect(last.label(before: .episode, isEpisode: true, nextEpisode: .yes) == "Next episode")
        #expect(early.label(before: .nothing, isEpisode: true, nextEpisode: .yes) == "Next episode")
        #expect(last.action(before: .nothing, isEpisode: true, nextEpisode: .yes) == .nextEpisode)
        #expect(last.leads(to: .nothing, isEpisode: true, nextEpisode: .yes))
        // The Movie Database says this is the last episode: skipping stays in this video.
        #expect(last.label(before: .nothing, isEpisode: true, nextEpisode: .no) == "Skip credits")
        #expect(last.label(before: .episode, isEpisode: true, nextEpisode: .no) == "Skip credits")
        #expect(early.label(before: .episode, isEpisode: true, nextEpisode: .no) == "Skip credits")
        #expect(last.action(before: .episode, isEpisode: true, nextEpisode: .no) == .skip)
        #expect(!last.leads(to: .episode, isEpisode: true, nextEpisode: .no))
        // Without an answer the library decides, and the credits of an episode are never hidden.
        #expect(last.label(before: .nothing, isEpisode: true, nextEpisode: .unknown) == "Skip credits")
        #expect(last.label(before: .episode, isEpisode: true, nextEpisode: .unknown) == "Next episode")
        #expect(last.label(before: .video, isEpisode: true, nextEpisode: .unknown) == "Play next")
        #expect(early.label(before: .nothing, isEpisode: true, nextEpisode: .unknown) == "Skip credits")
        #expect(early.label(before: .video, isEpisode: true, nextEpisode: .unknown) == "Skip credits")
        #expect(last.label(before: .nothing, isEpisode: true) == "Skip credits")
        // Recaps and intros keep their own rules for episodes.
        let intro = SkipPart(kind: .intro, start: 320, end: 600, isLast: false)
        #expect(intro.label(before: .episode, isEpisode: true, nextEpisode: .yes) == "Skip intro")
        #expect(intro.label(before: .episode, isEpisode: true, nextEpisode: .no) == "Skip intro")
        #expect(intro.action(before: .episode, isEpisode: true, nextEpisode: .yes) == .skip)
        let recap = SkipPart(kind: .recap, start: 0, end: 30, isLast: false)
        #expect(recap.label(before: .nothing, isEpisode: true, nextEpisode: .unknown) == "Skip recap")
    }

    @Test func question() {
        let (path, items) = SkipPart.path(for: TraktItem(title: TitleID(.show, 7), place: .init(season: 1, episode: 2)), duration: 2800.4)
        #expect(path == "v4/media" && items == ["tmdb_id": "7", "season": "1", "episode": "2", "duration_ms": "2800400"])
    }

    @Test func leavingDuringTheCredits() {
        var viewing = Viewing(isWatched: false)
        viewing.moved(to: 2400, duration: 2800)
        viewing.finish()
        #expect(viewing.isWatched && viewing.keepsRecord(at: 2400, duration: 2800))
    }

    @Test func theNextEpisode() throws {
        func file(_ id: Int, _ name: String, _ size: Int64 = 1) -> Download.File { .init(id: id, path: name, size: size) }
        let library = Library([
            Download(kind: .torrent, id: 1, name: "Sea.Life.S01", added: .now, ready: true, files: [
                file(1, "Sea.Life.S01/Sea.Life.S01E01.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E02.mkv"), file(9, "Sea.Life.S01/Sea.Life.S00E01.mkv"),
            ]),
            Download(kind: .torrent, id: 2, name: "Sea.Life.S01E02.2160p.mkv", added: .now, ready: true, files: [file(1, "Sea.Life.S01E02.2160p.mkv", 9)]),
            Download(kind: .torrent, id: 3, name: "Sea.Life.S02E01.mkv", added: .now, ready: true, files: [file(1, "Sea.Life.S02E01.mkv")]),
        ])
        let catalogue = Catalogue(library, Matches())
        func after(_ id: String) throws -> [String]? {
            let file = try #require(FileID(id))
            let video = try #require(library.videos[file])
            return catalogue.card(for: video.id)?.episodes(after: video, limit: 5, Positions())?.map(\.id.description)
        }
        // The same folder comes first, then other downloads and the next season, and never a special.
        #expect(try after("torrent:1:1") == ["torrent:1:2", "torrent:3:1"])
        #expect(try after("torrent:2:1") == ["torrent:3:1"])
        #expect(try after("torrent:3:1") == [])
    }

    @Test func newLists() {
        let now = Date(timeIntervalSince1970: 1_798_200_000)
        let home = ExploreList.atHome.request(page: 1, now: now)
        #expect(home.path == "discover/movie" && home.items["release_date.lte"] == "2026-12-25" && home.items["release_date.gte"] == "2026-09-26")
        let like = ExploreList.like(TitleID(.show, 7), name: "Sea Life")
        #expect(like.request(page: 2).path == "tv/7/recommendations" && like.kind == .show && like.title == "Because you watched Sea Life")
        #expect(ExploreList.rows(watched: []).count == 10)
    }
}
