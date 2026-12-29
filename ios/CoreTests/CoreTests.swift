import Foundation
import Testing
@testable import AirTVCore

@Suite struct TitleTests {
    @Test(arguments: [
        ("Garden.Route.2019.1080p.BluRay.x265.mkv", "Garden Route (2019)"),
        ("Family_Holidays_S02E05_The_Beach_720p.mkv", "Family Holidays, S2 E5, The Beach"),
        ("Drakensberg holiday, part 2.mp4", "Drakensberg holiday, part 2"),
        ("Garden Route (2019) [1080p].mkv", "Garden Route (2019)"),
        ("[Group] Sea Life - 05 [1080p].mkv", "Sea Life - 05"),
        ("Sea.Life.2x05.WEB-DL.DDP5.1.H.264-GRP.mkv", "Sea Life, S2 E5"),
        ("Sea.Life.S01E01-E02.Pilot.mkv", "Sea Life, S1 E1-2, Pilot"),
        ("Sea Life 2021 S01E03.mkv", "Sea Life 2021, S1 E3"),
        ("The Spider's Web.mkv", "The Spider's Web"),
        ("1917.2019.2160p.UHD.mkv", "1917 (2019)"),
        ("2012.mkv", "2012"),
        ("Version 2.5 of the talk.mp4", "Version 2.5 of the talk"),
        ("1080p.mkv", "1080p.mkv"),
        ("Clip.1920x1080.mp4", "Clip 1920x1080"),
    ])
    func files(name: String, title: String) { #expect(Title.tidy(file: name) == title) }

    @Test func folders() {
        #expect(Title.tidy(folder: "Sea.Life.S02.1080p.WEB-DL") == "Sea Life S02")
        #expect(Title.tidy(folder: "Christmas tapes") == "Christmas tapes")
    }
}

@Suite struct HandoffTests {
    private func track(_ codec: String, _ language: String = "en", _ selected: Bool = false) -> HandoffPlan.Track {
        .init(codec: codec, language: language, name: "", selected: selected)
    }

    @Test func soundTheTVCannotPlay() throws {
        let sameLanguage = try HandoffPlan(picture: "hevc", audio: [track("ac3", "fr"), track("dts", "eng", true), track("eac3", "en")], subtitles: [])
        #expect(sameLanguage.audio == 2 && sameLanguage.notices.count == 1)
        let otherLanguage = try HandoffPlan(picture: "hevc", audio: [track("truehd", "en", true), track("aac", "fr")], subtitles: [])
        #expect(otherLanguage.audio == 1)
        #expect(throws: HandoffPlan.Refusal.sound) { try HandoffPlan(picture: "h264", audio: [track("dts", "en", true)], subtitles: []) }
        #expect(throws: HandoffPlan.Refusal.picture) { try HandoffPlan(picture: "vc1", audio: [track("aac")], subtitles: []) }
    }

    @Test func subtitlesCountTextTracksOnly() throws {
        let plan = try HandoffPlan(picture: "h264", audio: [track("aac", "en", true)], subtitles: [track("hdmv_pgs_subtitle"), track("subrip", "en", true)])
        #expect(plan.subtitle == 0 && plan.notices.isEmpty)
        let image = try HandoffPlan(picture: "h264", audio: [], subtitles: [track("hdmv_pgs_subtitle", "en", true), track("subrip")])
        #expect(image.subtitle == nil && image.notices.count == 1 && image.findsSubtitles)
        let french = try HandoffPlan(picture: "h264", audio: [], subtitles: [track("hdmv_pgs_subtitle", "fr", true)])
        #expect(french.notices.count == 1 && !french.findsSubtitles)
    }

    @Test func leadFollowsRecentLoadTimes() {
        var times = LoadTimes()
        #expect(times.lead(woken: false) == 7)
        for time in [100.0, 3, 3, 4, 4, 6] { times.add(time, woken: false) }
        #expect(times.lead(woken: false) == 8.5)
        #expect(times.lead(woken: true) == 8.5)
        times.add(10, woken: true)
        #expect(times.lead(woken: true) == 12.5)
    }
}

@Suite struct SpeedTests {
    /// About the size of a real library. The limit is loose, because GitHub's machines vary.
    @Test func largeLibrary() {
        let downloads = (0..<360).map { number in
            let name = "Sea.Life.S0\(number % 9 + 1).1080p.WEB-DL.DDP5.1.H.264-GRP\(number)"
            return download(number, name, (0..<21).map { file($0, "\(name)/Sea.Life.S01E\(10 + $0).The.Long.Name.1080p.WEB-DL.H.264-GRP.mkv") })
        }
        var library = Library()
        let time = ContinuousClock().measure { library = Library(downloads) }
        #expect(library.videos.count == 7560)
        #expect(time < .seconds(4))
    }
}

private func file(_ id: Int, _ path: String, _ size: Int64 = 1_000_000_000) -> Download.File { .init(id: id, path: path, size: size) }

private func download(_ id: Int, _ name: String, days: Double = 0, _ files: [Download.File]) -> Download {
    Download(kind: .torrent, id: id, name: name, added: Date(timeIntervalSince1970: days * 86400), ready: true, files: files)
}

@Suite struct LibraryTests {
    let downloads = [
        download(1, "Drakensberg holiday", days: 3, [
            file(1, "Drakensberg holiday/Part 10.mkv"),
            file(2, "Drakensberg holiday/Part 2.mkv"),
            file(3, "Drakensberg holiday/Part 2.en.srt", 9000),
            file(4, "Drakensberg holiday/Extras/Café.mp4"),
            file(5, "Drakensberg holiday/sample.mkv", 20_000_000),
            file(6, "Drakensberg holiday/notes.txt", 100),
        ]),
        download(2, "Concert", days: 9, [file(1, "Concert/concert.mkv", 5_000_000_000), file(2, "Concert/English.srt", 9000)]),
        download(3, "Only text", [file(1, "Only text/a.txt")]),
    ]

    @Test func foldersAndSingles() throws {
        let library = Library(downloads)
        let items = SortOrder.name.sorted(library.items)
        #expect(items.map(\.name) == ["Drakensberg holiday", "concert"])
        let folder = try #require(library.folder("torrent:1"))
        #expect(folder.videoCount == 3)
        #expect(SortOrder.name.sorted(folder.items).map(\.name) == ["Extras", "Part 2", "Part 10"])
        #expect(library.folder("torrent:1/Extras")?.items.map(\.name) == ["Café"])
        #expect(SortOrder.size.sorted(library.items).map(\.name) == ["concert", "Drakensberg holiday"])
        #expect(SortOrder.added.sorted(library.items).map(\.name) == ["concert", "Drakensberg holiday"])
        #expect(library.recentlyAdded.first?.title == "concert")
    }

    @Test func hiddenFiles() {
        var all = downloads
        all[0].files.append(.init(id: 9, path: "Drakensberg holiday/bad.mkv", size: 1, infected: true))
        let library = Library(all, showHidden: true)
        let names = library.folder("torrent:1")!.items.map(\.name)
        #expect(names.contains("notes.txt") && names.contains("sample") && !names.contains("bad"))
        #expect(library.items.count == 3)
    }

    @Test func subtitlesAndNext() throws {
        let library = Library(downloads)
        let part2 = try #require(library.videos[FileID("torrent:1:2")!])
        #expect(library.subtitles(for: part2).map(\.name) == ["Part 2.en.srt"])
        #expect(library.following(part2).map(\.title) == ["Part 10"])
        let concert = try #require(library.videos[FileID("torrent:2:1")!])
        #expect(library.subtitles(for: concert).map(\.name) == ["English.srt"])
        #expect(library.following(concert).isEmpty)
    }

    @Test func search() {
        let library = SearchIndex(Library(downloads))
        #expect(library.search("cafe").map(\.name) == ["Café"])
        #expect(library.search("DRAKENS 10").map(\.name) == ["Part 10"])
        #expect(library.search("  ").isEmpty)
    }
}

@Suite struct ReplyTests {
    @Test func oddItems() throws {
        let body = Data(#"""
        {"success":true,"data":[
          {"id":7,"name":"Trip","created_at":"2025-03-01T10:20:30.123456+00:00","download_present":true,
           "files":[{"id":0,"name":"Trip/a.mkv","size":123},{"name":"no id"},{"id":2,"short_name":"b.mkv"}]},
          {"name":"no id"}, null,
          {"id":8}
        ]}
        """#.utf8)
        let page = TorBoxReply.downloads(try TorBoxReply.data(body), kind: .usenet)
        #expect(page.count == 4 && page.downloads.count == 2)
        #expect(page.downloads[0].files.map(\.path) == ["Trip/a.mkv", "b.mkv"])
        #expect(page.downloads[0].added == Date(timeIntervalSince1970: 1_740_824_430))
        #expect(!page.downloads[1].ready)
        let saved = try JSONDecoder().decode([Download].self, from: JSONEncoder().encode(page.downloads))
        #expect(saved == page.downloads)
    }

    @Test func failures() {
        #expect(throws: TorBoxReply.Failure(code: "BAD_TOKEN", detail: "No.")) {
            try TorBoxReply.data(Data(#"{"success":false,"error":"BAD_TOKEN","detail":"No.","data":null}"#.utf8))
        }
        #expect(throws: TorBoxReply.Failure.self) { try TorBoxReply.data(Data("<html>".utf8)) }
    }
}

@Suite struct PositionTests {
    private func record(_ file: String, _ position: Double, changed: Double, watched: Bool = false) -> PositionRecord {
        .init(file: file, title: file, folder: "", position: position, duration: 1000, watched: watched, changed: changed, device: "iPad")
    }

    @Test func newestWins() {
        var positions = Positions()
        let first = positions.put(record("torrent:1:1", 100, changed: 5))
        #expect(first)
        let older = positions.put(record("torrent:1:1", 50, changed: 4))
        #expect(!older)
        #expect(positions.start(of: FileID("torrent:1:1")!, or: []) == 100)
        positions.put(record("torrent:1:1", 950, changed: 6, watched: true))
        #expect(positions.start(of: FileID("torrent:1:1")!, or: []) == 0)
    }

    @Test func anotherSourceCarriesOn() throws {
        var positions = Positions()
        let (file, link) = (FileID("torrent:1:1")!, FileID("link:15:200013")!)
        positions.put(record("torrent:1:1", 300, changed: 5))
        // Another source starts a little earlier, the same one exactly.
        #expect(positions.start(of: link, or: [file]) == 290)
        #expect(positions.start(of: file, or: [link]) == 300)
        positions.put(record("link:15:200013", 600, changed: 6))
        #expect(positions.start(of: file, or: [link]) == 590)
        #expect(positions.start(of: FileID("torrent:2:1")!, or: [file, link]) == 590)
        // The title is known again after AirTV has been closed.
        #expect(try JSONDecoder().decode(Positions.self, from: JSONEncoder().encode(positions)).linked == [15])
        positions.put(record("link:15:200013", 950, changed: 7, watched: true))
        #expect(positions.start(of: file, or: [link]) == 0)
        positions.put(record("torrent:1:1", 4, changed: 8))
        #expect(positions.start(of: link, or: [file]) == 0)
    }

    @Test func continueWatching() {
        var positions = Positions()
        positions.put(record("a", 59, changed: 1))
        positions.put(record("b", 60, changed: 2))
        positions.put(record("c", 500, changed: 3))
        positions.put(record("d", 950, changed: 4, watched: true))
        #expect(positions.continueWatching.map(\.file) == ["c", "b"])
        #expect(positions.changed(since: 2).map(\.file) == ["d", "c"])
        let day = 86_400_000.0
        positions.prune(existing: ["a"], now: 91 * day)
        #expect(Set(positions.records.keys) == ["a"])
    }
}

@Suite struct TrackTests {
    @Test func matching() {
        let tracks = [TrackMemory(language: "afr", name: ""), .init(language: "eng", name: "Commentary"), .init(language: "eng", name: "Stereo")]
        #expect(TrackChoice.match(.init(language: "en", name: "Stereo"), in: tracks) == 2)
        #expect(TrackChoice.match(.init(language: "en-GB", name: "Other"), in: tracks) == 1)
        #expect(TrackChoice.match(.init(language: "fr", name: ""), in: tracks) == nil)
        #expect(TrackChoice.name(of: "eng") == "English")
        #expect(TrackChoice.name(of: "und") == nil)
    }
}

@Suite struct GuessTests {
    private func guess(_ file: String, _ path: [String] = ["x"], _ companions: Int = 1) -> Guess? { Guess(file: file, path: path, companions: companions) }

    @Test(arguments: [
        ("Garden.Route.2019.1080p.BluRay.x265.mkv", "Garden Route", 2019),
        ("1917.2019.2160p.UHD.mkv", "1917", 2019),
        ("The Spider's Web.mkv", "The Spider's Web", nil),
        ("Blade.Runner.2049.2017.2160p.mkv", "Blade Runner 2049", 2017),
    ] as [(String, String, Int?)])
    func movies(file: String, name: String, year: Int?) {
        let found = guess(file)
        #expect(found?.kind == .movie && found?.name == name && found?.year == year)
    }

    @Test func movieNamedByItsFolder() {
        #expect(guess("movie.mkv", ["Garden.Route.2019.1080p"])?.name == "Garden Route")
        #expect(guess("Part 1.mkv", ["Trips 2019"], 5)?.name == "Part 1")
    }

    @Test func shows() {
        let usual = guess("Sea.Life.2021.S02E05.The.Beach.720p.mkv")
        #expect(usual?.kind == .show && usual?.name == "Sea Life" && usual?.year == 2021 && usual?.season == 2 && usual?.episodes == [5])
        #expect(guess("Sea.Life.S01E01-E03.mkv")?.episodes == [1, 2, 3])
        #expect(guess("S01E04.mkv", ["Sea.Life.S01.1080p"])?.name == "Sea Life")
        #expect(guess("05 - The Beach.mkv", ["Sea Life (2021)", "Season 2"], 8)?.key == usual?.key)
        #expect(guess("05 - The Beach.mkv", ["Sea Life (2021)", "Season 2"], 8)?.season == 2)
        let numbered = guess("[Group] Sea Life - 05 [1080p].mkv", ["Sea Life"], 12)
        #expect(numbered?.name == "Sea Life" && numbered?.season == 1 && numbered?.episodes == [5])
        #expect(guess("Sea Life S00E01.mkv")?.season == 0)
    }

    @Test func extras() {
        #expect(guess("Sea.Life.2019.Trailer.mkv") == nil)
        #expect(guess("Cast.mkv", ["Sea Life (2019)", "Featurettes"]) == nil)
        #expect(guess("Trailer Park Holiday 2011.mkv")?.name == "Trailer Park Holiday")
    }
}

@Suite struct CatalogueTests {
    private func summary(_ kind: Guess.Kind, _ number: Int, _ name: String, _ year: Int?, popularity: Double = 5) -> TitleSummary {
        .init(id: .init(kind, number), name: name, originalName: name, year: year, overview: "", genres: [], popularity: popularity)
    }

    @Test func matching() throws {
        let sea = try #require(Guess(file: "Sea.Life.2019.mkv", path: ["x"], companions: 1))
        let results = [summary(.movie, 1, "Sea Life", 1987, popularity: 90), summary(.movie, 2, "The Sea Life", 2019), summary(.movie, 3, "Sea", 2019)]
        #expect(TitleMatch.best(for: sea, in: results)?.id.number == 2)
        #expect(TitleMatch.best(for: sea, in: [results[0]]) == nil)
        let unknown = try #require(Guess(file: "Grans birthday.mkv", path: ["x"], companions: 1))
        #expect(TitleMatch.best(for: unknown, in: [summary(.movie, 4, "Birthday Girl", 2001)]) == nil)
        let and = try #require(Guess(file: "Salt.and.Sand.S01E01.mkv", path: ["x"], companions: 1))
        #expect(TitleMatch.best(for: and, in: [summary(.show, 5, "Salt & Sand", 2020)])?.id.number == 5)
    }

    @Test func oneCardForManyFiles() throws {
        let library = Library([
            download(1, "Sea.Life.S01.1080p", [file(1, "Sea.Life.S01.1080p/Sea.Life.S01E01.mkv"), file(2, "Sea.Life.S01.1080p/Sea.Life.S01E02.mkv")]),
            download(2, "Sea Life S02E01 2160p", [file(1, "Sea Life S02E01 2160p.mkv")]),
            download(3, "SeaLife.S01E01.2160p", [file(1, "SeaLife.S01E01.2160p.mkv", 9_000_000_000)]),
            download(4, "Garden.Route.2019", [file(1, "Garden.Route.2019.mkv")]),
        ])
        #expect(Catalogue(library, Matches()).cards.count == 3)
        var matches = Matches()
        matches.titles[.init(.show, 7)] = summary(.show, 7, "Sea Life", 2020)
        for key in ["show:sea life:", "show:sealife:"] { matches.entries[key] = .init(title: .init(.show, 7), time: .now) }
        let catalogue = Catalogue(library, matches)
        #expect(catalogue.cards.map(\.name) == ["Garden Route", "Sea Life"])
        let show = try #require(catalogue.card("show:7"))
        #expect(show.seasons == [1, 2] && show.episodes(in: 1) == [1, 2])
        #expect(show.versions(season: 1, episode: 1).map(\.id.download) == [3, 1])

        var positions = Positions()
        #expect(show.current(positions) == .init(season: 1, episode: 1))
        func watch(_ file: String, _ time: Double, _ watched: Bool) {
            positions.put(.init(file: file, title: "", folder: "", position: 100, duration: 1000, watched: watched, changed: time, device: ""))
        }
        watch("torrent:1:1", 10, false)
        #expect(show.version(season: 1, episode: 1, positions)?.id.download == 1)
        watch("torrent:1:2", 20, true)
        #expect(show.current(positions) == .init(season: 2, episode: 1))
        #expect(matches.needsLookup("movie:garden route:2019") && !matches.needsLookup("show:sea life:"))
    }
}

@Suite struct DetailTests {
    @Test func quality() {
        #expect(Title.quality(of: "Garden.Route.2019.2160p.UHD.REMUX.DV.HDR10.mkv") == "4K, Dolby Vision, HDR, Remux")
        #expect(Title.quality(of: "Garden Route.mkv").isEmpty)
    }

    @Test func homeVideosStayInTheirFolder() {
        let library = Library([
            download(1, "Drakensberg holiday", [file(1, "Drakensberg holiday/Part 1.mkv"), file(2, "Drakensberg holiday/Part 2.mkv")]),
            download(2, "Concert", [file(1, "Concert/Part 1.mkv"), file(2, "Concert/Part 2.mkv")]),
            download(3, "Party.mkv", [file(1, "Party.mkv")]),
        ])
        let catalogue = Catalogue(library, Matches())
        #expect(catalogue.cards.map(\.name) == ["Concert", "Drakensberg holiday", "Party"])
        #expect(catalogue.cards.map(\.folder) == ["torrent:2", "torrent:1", nil])
        #expect(Array(catalogue.guesses.keys) == ["movie:party:"])
    }

    @Test func movieDatabaseReplies() throws {
        let results = MovieDatabaseReply.results(Data(#"""
        {"results":[{"id":7,"name":"Sea Life","original_name":"Sea Life","first_air_date":"2020-03-01","overview":"Fish.","genre_ids":[16,99],
          "vote_average":7.5,"vote_count":12,"poster_path":"/p.jpg","backdrop_path":null,"popularity":3.5},{"name":"no id"}]}
        """#.utf8), kind: .show, genres: [16: "Animation"])
        #expect(results.count == 1 && results[0].year == 2020 && results[0].genres == ["Animation"] && results[0].poster == "/p.jpg")
        let details = try #require(MovieDatabaseReply.details(Data(#"""
        {"id":7,"name":"Sea Life","original_name":"Sea Life","first_air_date":"2020-03-01","genres":[{"id":16,"name":"Animation"}],"overview":"Fish.",
         "vote_average":0,"vote_count":0,"status":"Ended","episode_run_time":[42],"networks":[{"name":"Channel"}],"created_by":[{"id":3,"name":"Maker"}],
         "spoken_languages":[{"english_name":"English"}],"origin_country":["ZA"],
         "seasons":[{"season_number":1,"name":"Season 1","episode_count":2}],
         "credits":{"cast":[{"id":1,"name":"Actor","character":"Fish","profile_path":"/a.jpg"}],"crew":[{"id":2,"name":"Writer","job":"Writer"}]},
         "content_ratings":{"results":[{"iso_3166_1":"US","rating":"TV-G"}]},
         "videos":{"results":[{"site":"YouTube","type":"Trailer","key":"abc","official":true}]}}
        """#.utf8), kind: .show))
        #expect(details.summary.rating == nil && details.certificate == "TV-G" && details.minutes == 42 && details.trailer == "abc")
        #expect(details.cast.map(\.role) == ["Fish"] && details.makers.map(\.name) == ["Maker"] && details.seasons.map(\.number) == [1])
        let episodes = MovieDatabaseReply.episodes(Data(#"{"episodes":[{"episode_number":2,"name":"Tide","overview":"Up.","still_path":"/s.jpg","runtime":40}]}"#.utf8))
        #expect(episodes.map(\.name) == ["Tide"] && episodes[0].minutes == 40)
    }
}

@Suite struct ContinuingTests {
    private func record(_ file: String, _ position: Double, watched: Bool = false, changed: Double) -> PositionRecord {
        PositionRecord(file: file, title: "", folder: "", position: position, duration: 1000, watched: watched, changed: changed, device: "")
    }

    @Test func eachTitleOnce() {
        let library = Library([
            download(1, "Sea.Life.S01", [file(1, "Sea.Life.S01/Sea.Life.S01E01.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E02.mkv")]),
            download(2, "Garden.Route.2019.1080p", [file(1, "Garden.Route.2019.1080p/Garden.Route.2019.1080p.mkv")]),
            download(3, "Garden.Route.2019.2160p", [file(1, "Garden.Route.2019.2160p/Garden.Route.2019.2160p.mkv")]),
        ])
        let catalogue = Catalogue(library, Matches())
        var positions = Positions()
        positions.put(record("torrent:1:1", 200, changed: 1))
        positions.put(record("torrent:1:2", 300, changed: 2))
        positions.put(record("torrent:2:1", 300, changed: 3))
        func names() -> [String] {
            catalogue.continuing(positions.continueWatching.compactMap { FileID($0.file).flatMap { library.videos[$0] } }, positions).map(\.id.description)
        }
        #expect(names() == ["torrent:2:1", "torrent:1:2"])
        // The other version of the movie was watched to the end.
        positions.put(record("torrent:3:1", 0, watched: true, changed: 4))
        #expect(names() == ["torrent:1:2"])
        #expect(catalogue.search("garden").count == 1 && catalogue.card("show:sea life:") != nil)
    }
}

@Suite struct LibraryForTVTests {
    @Test func versionFollowsTheLibrary() throws {
        let library = Library([
            download(1, "Sea.Life.S01", [file(1, "Sea.Life.S01/Sea.Life.S01E01.1080p.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E01.1080p.srt")]),
            download(2, "Garden.Route.2019.1080p", [file(1, "Garden.Route.2019.1080p/Garden.Route.2019.1080p.mkv")]),
        ])
        let made = LibraryForTV(Catalogue(library, Matches()), library, movieKey: "a")
        #expect(made.version == LibraryForTV(Catalogue(library, Matches()), library, movieKey: "a").version)
        #expect(made.version != LibraryForTV(Catalogue(library, Matches()), library, movieKey: "b").version)
        #expect(made.parts.count == 1 && made.parts[0].titles.map(\.kind) == ["movie", "show"])
        let episode = made.parts[0].titles[1].files[0]
        #expect(episode.season == 1 && episode.episodes == [1] && episode.srt?.count == 1 && episode.detail.hasPrefix("1080p"))
    }
}

@Suite struct ExploreTests {
    @Test func requests() {
        let old = ExploreList.browse(.init(kind: .show, genre: 18, decade: 1970)).request(page: 2)
        #expect(old.path == "discover/tv")
        #expect(old.items["with_genres"] == "18" && old.items["page"] == "2")
        #expect(old.items["first_air_date.gte"] == "1970-01-01" && old.items["first_air_date.lte"] == "1979-12-31")
        #expect(ExploreList.trending(.movie).request(page: 1).path == "trending/movie/week")
        #expect(ExploreList.search("sea").request(page: 1).items["query"] == "sea")
        #expect(ExploreList.decades(until: 2026).first == 2020 && ExploreList.decades(until: 2026).last == 1920)
    }

    @Test func providers() throws {
        func items(_ provider: String, _ kind: Guess.Kind) -> [String: String] {
            ExploreList.browse(.init(kind: kind, genre: 18, provider: provider)).request(page: 1).items
        }
        let shows = items("bbc", .show)
        #expect(shows["with_networks"] == "4|332|3|100|1155" && shows["with_genres"] == "18" && shows["watch_region"] == nil)
        #expect(items("bbc", .movie)["with_companies"] == "288")
        let streaming = items("netflix", .movie)
        #expect(streaming["with_watch_providers"] == "8" && streaming["watch_region"] == "ZA" && streaming["with_networks"] == nil)
        #expect(ExploreList.browse(.init(kind: .show, provider: "bbc")).title == "BBC")
        #expect(Set(Provider.all.map(\.id)).count == Provider.all.count)

        // Genres differ between movies and shows. A provider without movies goes to its shows.
        let showmax = try #require(Provider.named("showmax"))
        let netflix = ExploreList.Filter(kind: .movie, genre: 18, decade: 2010, provider: "netflix")
        #expect(netflix.with(showmax) == .init(kind: .show, decade: 2010, provider: "showmax"))
        #expect(netflix.with(.movie) == netflix && netflix.cleared == .init(kind: .movie, provider: "netflix"))
        // JustWatch has to be named where its data is used, and only there.
        #expect(Provider.all.allSatisfy { !$0.has(.movie) || $0.note(.movie).contains("JustWatch") == ($0.items(.movie)["watch_region"] != nil) })
    }

    @Test func mixedResults() {
        let reply = Data(#"""
        {"page":1,"total_pages":3,"results":[
          {"id":5,"media_type":"movie","title":"Garden Route","release_date":"1974-05-01","genre_ids":[18]},
          {"id":6,"media_type":"person","name":"Sample Actor"},
          {"id":7,"media_type":"tv","name":"Sea Life","first_air_date":"2020-01-01","genre_ids":[16]}]}
        """#.utf8)
        let page = MovieDatabaseReply.page(reply, kind: nil, genres: [.movie: [18: "Drama"], .show: [16: "Animation"]])
        #expect(page.titles.map(\.id.description) == ["movie:5", "show:7"])
        #expect(page.titles.map(\.genres) == [["Drama"], ["Animation"]])
        #expect(page.hasMore)
        #expect(!MovieDatabaseReply.page(Data(#"{"page":3,"total_pages":3,"results":[]}"#.utf8), kind: .movie, genres: [:]).hasMore)
    }
}

@Suite struct MatchingTests {
    private func summary(_ kind: Guess.Kind, _ number: Int, _ name: String, _ year: Int?) -> TitleSummary {
        .init(id: .init(kind, number), name: name, originalName: name, year: year, overview: "", genres: [], popularity: 5)
    }

    private func guess(_ file: String) throws -> Guess { try #require(Guess(file: file, path: ["x"], companions: 1)) }

    @Test(arguments: [
        ("Spring Concert 2019-05-12.mp4", "Spring Concert", 2019, true),
        ("12.05.2019 Spring Concert.mp4", "Spring Concert", 2019, true),
        ("20190512_Spring_Concert.mp4", "Spring Concert", 2019, true),
        ("Spring Concert - 12 May 2019.mp4", "Spring Concert", 2019, true),
        ("Sea | Life ~ The Return 2019 1080p.mkv", "Sea Life The Return", 2019, false),
        ("Blade.Runner.2049.2017.2160p.mkv", "Blade Runner 2049", 2017, false),
    ] as [(String, String, Int?, Bool)])
    func names(file: String, name: String, year: Int?, isDated: Bool) throws {
        let found = try guess(file)
        #expect(found.name == name && found.year == year && found.isDated == isDated)
    }

    @Test func yearsAfterEpisodes() throws {
        #expect(try guess("Sea.Life.S01E02.2019.1080p.mkv").year == 2019)
        #expect(try guess("Sea Life S01E02 Low Tide (2020).mkv").year == 2020)
        #expect(try guess("Sea Life S01E02 Summer of 1969.mkv").year == nil)
    }

    @Test func partialNames() throws {
        let long = try guess("Sea Life The Return Behind Glass.mkv")
        #expect(TitleMatch.best(for: long, in: [summary(.movie, 1, "Sea Life The Return", 2019)])?.id.number == 1)
        #expect(TitleMatch.best(for: try guess("Garden Route.mkv"), in: [summary(.movie, 2, "The Garden Route Mystery", 2019)])?.id.number == 2)
        #expect(TitleMatch.best(for: try guess("Garden Route 2.mkv"), in: [summary(.movie, 3, "Garden Route", 2019)]) == nil)
        #expect(TitleMatch.best(for: try guess("Garden Route Mystery 2011.mkv"), in: [summary(.movie, 4, "Garden Route", 2019)]) == nil)
        #expect(Title.queries(for: "Sea Life Extended [Group] The Long Way Home") == [
            "Sea Life Extended [Group] The Long Way Home", "Sea Life The Long Way Home", "Sea Life The Long Way", "Sea Life The Long", "Sea Life The",
            "Sea Life", "Long Way Home",
        ])
    }

    @Test func subtitlesWithoutPunctuation() throws {
        let long = try guess("Seaside The Long Way Home Again 2019.mkv")
        #expect(TitleMatch.best(for: long, in: [summary(.movie, 1, "Seaside", 2019)])?.id.number == 1)
        #expect(TitleMatch.best(for: long, in: [summary(.movie, 1, "Seaside", 2016)]) == nil)
        #expect(TitleMatch.best(for: long, in: [summary(.movie, 1, "Seaside", 2019), summary(.movie, 2, "Seaside: The Long Way Home Again", 2019)])?.id.number == 2)
        #expect(Title.queries(for: "Seaside The Long Way Home Again").contains("Seaside"))
    }

    @Test func episodesThatAreMovies() throws {
        let library = Library([
            download(1, "Sea Stories", [file(1, "Sea Stories/Sea Stories S01E01 The Long Way Home.mkv"), file(2, "Sea Stories/Sea Stories S01E02 Low Tide.mkv")]),
            download(2, "Garden Route 1x01.mkv", [file(1, "Garden Route 1x01.mkv")]),
        ])
        var matches = Matches()
        #expect(Set(Catalogue(library, matches).guesses.keys) == ["show:sea stories:", "show:garden route:"])
        // Once the shows were not found, each episode is looked up as a movie.
        for key in ["show:sea stories:", "show:garden route:"] { matches.entries[key] = .init(title: nil, time: .now) }
        let guesses = Catalogue(library, matches).guesses
        #expect(guesses.keys.filter { $0.hasPrefix("movie") }.sorted() == ["movie:garden route:", "movie:low tide:", "movie:the long way home:"])
        #expect(guesses["movie:low tide:"]?.isStrict == true && guesses["movie:garden route:"]?.isStrict == false)
        matches.titles[.init(.movie, 5)] = summary(.movie, 5, "The Long Way Home", 1999)
        matches.entries["movie:the long way home:"] = .init(title: .init(.movie, 5), time: .now)
        let catalogue = Catalogue(library, matches)
        #expect(catalogue.card("movie:5")?.entries.map(\.video.id.file) == [1])
        #expect(catalogue.cards.map(\.name) == ["Garden Route", "Sea Stories", "The Long Way Home"])
    }

    @Test func almostTheSameName() throws {
        #expect(Alike.groups([("Garden walk A12", nil), ("Concert", 2019), ("Garden walk B7", nil), ("Concert", 2020), ("Beach", nil)]) == [[0, 2]])
        #expect(Alike.groups([("Evening at the harbour", nil), ("Evening at the harbor", nil), ("Evening on a boat", nil)]) == [[0, 1]])
        #expect(Alike.name(["Garden walk A12", "Garden walk B7"]) == "Garden walk")
        #expect(Alike.name(["Evening at the harbour", "Evening at the harbor"]) == "Evening at the")
        let library = Library([download(1, "Garden walk A12.mkv", [file(1, "Garden walk A12.mkv")]), download(2, "Garden walk B7.mkv", [file(1, "Garden walk B7.mkv")]),
                               download(3, "The beach.mkv", [file(1, "The beach.mkv")])])
        let catalogue = Catalogue(library, Matches())
        #expect(catalogue.cards.map(\.name) == ["Garden walk", "The beach"] && catalogue.cards[0].isCollection && catalogue.cards[0].entries.count == 2)
        // They are still looked up one by one.
        #expect(catalogue.guesses.count == 3)
    }

    @Test func differentYearsStayApart() throws {
        let library = Library([
            download(1, "Sea.Life.2019.S01E01", [file(1, "Sea.Life.2019.S01E01.mkv")]),
            download(2, "Sea.Life.2021.S01E01", [file(1, "Sea.Life.2021.S01E01.mkv")]),
            download(3, "Sea.Life.S01E02", [file(1, "Sea.Life.S01E02.mkv")]),
        ])
        #expect(Catalogue(library, Matches()).cards.count == 2)
        var matches = Matches()
        matches.titles[.init(.show, 7)] = summary(.show, 7, "Sea Life", 2021)
        for key in ["show:sea life:2019", "show:sea life:2021", "show:sea life:"] { matches.entries[key] = .init(title: .init(.show, 7), time: .now) }
        let catalogue = Catalogue(library, matches)
        #expect(catalogue.cards.count == 2)
        #expect(Set(try #require(catalogue.card("show:7")).entries.map(\.video.id.download)) == [2, 3])
        #expect(catalogue.card("show:7@2019")?.year == 2019)
    }

    @Test func filesLinkedByHandJoinTheirTitle() throws {
        let library = Library([
            download(1, "Sea.Life.2020.S01", [file(1, "Sea.Life.2020.S01/Sea.Life.2020.S01E01.mkv"), file(2, "Sea.Life.2020.S01/Sea.Life.2020.S01E02.mkv")]),
            download(2, "SL 2014 S01E02", [file(1, "SL 2014 S01E02.mkv")]),
            download(3, "SL 2014 S02E01", [file(1, "SL 2014 S02E01.mkv")]),
            download(4, "Garden.Route.2019", [file(1, "Garden.Route.2019.mkv")]),
            download(5, "GR restored 2023", [file(1, "GR restored 2023.mkv")]),
        ])
        var matches = Matches()
        matches.titles[.init(.show, 7)] = summary(.show, 7, "Sea Life", 2020)
        matches.titles[.init(.movie, 5)] = summary(.movie, 5, "Garden Route", 2019)
        matches.entries["show:sea life:2020"] = .init(title: .init(.show, 7), time: .now)
        matches.entries["movie:garden route:2019"] = .init(title: .init(.movie, 5), time: .now)
        let before = Catalogue(library, matches)
        for video in [2, 3, 5] {
            let card = try #require(before.card(for: FileID(kind: .torrent, download: video, file: 1)))
            for key in card.keys { matches.entries[key] = .init(title: video == 5 ? .init(.movie, 5) : .init(.show, 7), time: .now, isChosen: true) }
        }
        let catalogue = Catalogue(library, matches)
        #expect(catalogue.cards.map(\.id) == ["movie:5", "show:7"])
        let show = try #require(catalogue.card("show:7"))
        #expect(show.year == 2020 && show.episodes(in: 1) == [1, 2] && show.episodes(in: 2) == [1])
        #expect(show.versions(season: 1, episode: 2).count == 2)
        #expect(catalogue.card("movie:5")?.versions().count == 2)
        // The TV gets the same titles.
        let titles = LibraryForTV(catalogue, library, movieKey: "").parts.flatMap(\.titles)
        #expect(titles.map(\.id) == ["movie:5", "show:7"] && titles[1].files.count == 4)
        #expect(titles[1].files.contains { $0.file == "torrent:3:1" && $0.season == 2 && $0.episodes == [1] })
    }

    @Test func filesLinkedByHandFindTheirEpisode() throws {
        let names = [
            "SL Season 2 Episode 3.mkv", "Low Tide.mkv", "SL doc 2020-03-08.mkv", "Sea Life.mkv", "Low Tide Part 2.mkv", "Low Tide 5.mkv", "Tide.mkv",
        ]
        let library = Library(
            [download(50, "Sea.Life.S01E01", [file(1, "Sea.Life.S01E01.mkv")])]
                + names.enumerated().map { download($0 + 1, $1, [file(1, $1)]) }
                + [download(60, "Series 2", [file(1, "Series 2/Harbour lights.mkv")])]
        )
        var matches = Matches()
        matches.titles[.init(.show, 7)] = summary(.show, 7, "Sea Life", 2020)
        matches.entries["show:sea life:"] = .init(title: .init(.show, 7), time: .now)
        for video in library.videos.values where video.id.download != 50 {
            let guess = try #require(Guess(file: video.fileName, path: video.path, companions: 1))
            for key in [guess.key, guess.series?.key, "folder:\(video.folder)"].compactMap(\.self) {
                matches.entries[key] = .init(title: .init(.show, 7), time: .now, isChosen: true)
            }
        }
        func place(_ download: Int) -> String {
            let entry = Catalogue(library, matches).entry(for: FileID(kind: .torrent, download: download, file: 1))
            return "\(entry?.season ?? -1):\(entry?.episodes ?? [])"
        }
        #expect(Catalogue(library, matches).cards.count == 1 && Catalogue(library, matches).linked == [.init(.show, 7)])
        // The words in a name are enough by themselves.
        #expect(place(1) == "2:[3]" && place(60) == "2:[4]")

        matches.listed = [.init(.show, 7): [
            .init(season: 1, number: 1, name: "Sea Life", aired: "2020-03-01"), .init(season: 1, number: 2, name: "Tide", aired: "2020-03-08"),
            .init(season: 1, number: 3, name: "Episode 3"), .init(season: 2, number: 1, name: "Low Tide"), .init(season: 2, number: 2, name: "Low Tide Part 2"),
            .init(season: 2, number: 3, name: "Rocks"), .init(season: 2, number: 9, name: "Harbour Lights"),
        ]]
        #expect(place(1) == "2:[3]")
        #expect(place(2) == "2:[1]")
        #expect(place(3) == "1:[2]")
        #expect(place(5) == "2:[2]")
        #expect(place(7) == "1:[2]")
        #expect(place(60) == "2:[9]")
        // What fits nothing follows after the last episode that the season has.
        #expect(Set([place(4), place(6)]) == ["1:[4]", "1:[5]"])
    }

    @Test func seasonsInFollowingYearsStayTogether() throws {
        func shows(_ names: String...) -> [String] {
            let library = Library(names.enumerated().map { download($0 + 1, $1, [file(1, "\($1).mkv")]) })
            return Catalogue(library, Matches()).cards.map { "\($0.year ?? 0): \($0.seasons)" }.sorted()
        }
        #expect(shows("Sea Life 2019 S01E01", "Sea Life 2020 S02E01", "Sea Life 2021 S03E01") == ["2019: [1, 2, 3]"])
        #expect(shows("Sea Life 2008 S01E01", "Sea Life 2018 S01E01") == ["2008: [1]", "2018: [1]"])
        #expect(shows("Sea Life 2008 S01E01", "Sea Life 2009 S02E01", "Sea Life 2018 S01E01", "Sea Life 2019 S02E01") == ["2008: [1, 2]", "2018: [1, 2]"])
        #expect(shows("Sea Life 2008 S01E01", "Sea Life 2008 S02E01", "Sea Life 2018 S01E01", "Sea Life 2018 S02E01") == ["2008: [1, 2]", "2018: [1, 2]"])
        // A name spelled in another way, but with the same title in The Movie Database.
        var matches = Matches()
        matches.titles[.init(.show, 7)] = summary(.show, 7, "Sea Life", 2019)
        for key in ["show:sea life:2019", "show:sealife:2020"] { matches.entries[key] = .init(title: .init(.show, 7), time: .now) }
        let library = Library([download(1, "a", [file(1, "Sea Life 2019 S01E01.mkv")]), download(2, "b", [file(1, "SeaLife 2020 S02E01.mkv")])])
        #expect(Catalogue(library, matches).cards.map(\.seasons) == [[1, 2]])
    }

    @Test func similarNames() throws {
        let library = Library([
            download(1, "Tapes", [file(1, "Tapes/Story 1 Introduction.mkv"), file(2, "Tapes/Story 2 Practice.mkv"), file(3, "Tapes/The beach.mkv"), file(4, "Tapes/At home.mkv")]),
            download(2, "Story 3 Ending", [file(1, "Story 3 Ending.mkv")]),
            download(3, "Clips", [file(1, "Clips/Clip 1.mkv"), file(2, "Clips/Clip 2.mkv")]),
        ])
        let catalogue = Catalogue(library, Matches())
        #expect(catalogue.cards.map(\.name) == ["Clips", "Story", "Tapes"])
        #expect(catalogue.cards.allSatisfy { $0.isCollection } && catalogue.cards[1].entries.count == 3 && catalogue.cards[1].folder == nil)

        // Linked by hand, the numbers become episodes. A folder without numbers follows the names.
        var matches = Matches()
        matches.titles[.init(.show, 9)] = summary(.show, 9, "Story Time", 2010)
        matches.titles[.init(.show, 8)] = summary(.show, 8, "Tapes", 2010)
        for key in catalogue.cards[1].keys { matches.entries[key] = .init(title: .init(.show, 9), time: .now, isChosen: true) }
        for key in catalogue.cards[2].keys { matches.entries[key] = .init(title: .init(.show, 8), time: .now, isChosen: true) }
        let linked = Catalogue(library, matches)
        #expect(linked.card("show:9")?.episodes(in: 1) == [1, 2, 3])
        #expect(linked.card("show:8")?.version(season: 1, episode: 1, Positions())?.title == "At home")
    }
}

@Suite struct ViewingTests {
    private func play(_ viewing: inout Viewing, from start: Double, seconds: Int) {
        for second in 0...seconds { viewing.moved(to: start + Double(second), duration: 1000) }
    }

    @Test func aMinuteAgainMakesItStarted() {
        var viewing = Viewing(isWatched: true)
        play(&viewing, from: 300, seconds: 60)
        #expect(viewing.isWatched && viewing.keepsRecord(at: 360, duration: 1000))
        play(&viewing, from: 361, seconds: 1)
        #expect(!viewing.isWatched && !viewing.keepsRecord(at: 362, duration: 1000))
        play(&viewing, from: 899, seconds: 1)
        #expect(viewing.isWatched && !viewing.keepsRecord(at: 900, duration: 1000))
    }

    @Test func skipsDoNotCount() {
        var viewing = Viewing(isWatched: true)
        for place in stride(from: 0.0, to: 800, by: 10) { viewing.moved(to: place, duration: 1000) }
        #expect(viewing.isWatched)
        var new = Viewing(isWatched: false)
        play(&new, from: 0, seconds: 5)
        #expect(!new.isWatched && !new.keepsRecord(at: 5, duration: 1000))
    }
}

@Suite struct MarkingTests {
    @Test func seasonsAndUpToHere() throws {
        let names = ["S01E01", "S01E02", "S02E01", "S02E02", "S00E01"]
        let library = Library([download(1, "Sea.Life", names.enumerated().map { file($0.offset + 1, "Sea.Life/Sea.Life.\($0.element).mkv") })])
        let card = try #require(Catalogue(library, Matches()).card("show:sea life:"))
        var positions = Positions()
        var time = 0.0
        func numbers(_ range: TitleCard.Range, _ watched: Bool) -> [Int] { card.files(toMark: range, watched: watched, positions).map(\.id.file) }
        func mark(_ range: TitleCard.Range, _ watched: Bool) {
            for video in card.files(toMark: range, watched: watched, positions) {
                time += 1
                positions.put(.init(file: video.id.description, title: "", folder: "", position: 0, duration: 0, watched: watched, changed: time, device: ""))
            }
        }
        #expect(numbers(.upTo(.init(season: 2, episode: 1)), true) == [1, 2, 3])
        #expect(numbers(.upTo(.init(season: 0, episode: 1)), true) == [5])
        #expect(numbers(.season(1), false) == [])
        mark(.upTo(.init(season: 2, episode: 1)), true)
        #expect(card.isWatched(.season(1), positions) && !card.isWatched(.season(2), positions) && card.hasStarted(.season(2), positions))
        #expect(card.current(positions) == .init(season: 2, episode: 2))
        // Marking what is watched already still moves the place to carry on.
        #expect(numbers(.season(1), true) == [2])
        mark(.season(1), false)
        #expect(card.current(positions) == .init(season: 1, episode: 1))
        #expect(card.end(of: .season(1)) == nil && card.end(of: .season(2)) == .init(season: 2, episode: 2))
        #expect(card.end(of: .place(.init(season: 1, episode: 1))) == nil && card.end(of: .all) == nil)
        mark(.all, true)
        #expect(card.isWatched(.all, positions))
    }
}

@Suite struct FilterTests {
    @Test func librarySelection() throws {
        let library = Library([
            download(1, "Sea.Life.S01", [file(1, "Sea.Life.S01/Sea.Life.S01E01.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E02.mkv")]),
            download(2, "Garden.Route.2019.mkv", [file(1, "Garden.Route.2019.mkv")]),
            download(3, "Old.Harbour.1974.mkv", [file(1, "Old.Harbour.1974.mkv")]),
        ])
        var matches = Matches()
        matches.titles[.init(.show, 7)] = .init(id: .init(.show, 7), name: "Sea Life", originalName: "Sea Life", year: 2020, overview: "", genres: ["Animation"],
                                               rating: 7.5, popularity: 1, language: "en", themes: ["ocean", "friendship"])
        matches.titles[.init(.movie, 8)] = .init(id: .init(.movie, 8), name: "Garden Route", originalName: "Garden Route", year: 2019, overview: "", genres: ["Drama"],
                                                rating: 5, popularity: 1, language: "af", themes: ["ocean"])
        matches.entries["show:sea life:"] = .init(title: .init(.show, 7), time: .now)
        matches.entries["movie:garden route:2019"] = .init(title: .init(.movie, 8), time: .now)
        let cards = Catalogue(library, matches).cards
        var positions = Positions()
        func shown(_ change: (inout TitleFilter) -> Void) -> [String] {
            var filter = TitleFilter()
            change(&filter)
            return cards.filter { filter.shows($0, positions) }.map(\.name)
        }
        #expect(shown { _ in } == ["Garden Route", "Old Harbour", "Sea Life"])
        #expect(shown { $0.lacksDetails = true } == ["Old Harbour"])
        #expect(shown { $0.theme = "ocean" } == ["Garden Route", "Sea Life"])
        #expect(shown { $0.rating = 7 } == ["Sea Life"] && shown { $0.language = "af" } == ["Garden Route"] && shown { $0.decade = 1970 } == ["Old Harbour"])
        #expect(shown { $0.kind = .movie; $0.genre = "Animation" } == [])
        func mark(_ file: String, _ time: Double) { positions.put(.init(file: file, title: "", folder: "", position: 0, duration: 0, watched: true, changed: time, device: "")) }
        mark("torrent:1:1", 1)
        #expect(shown { $0.state = .started } == ["Sea Life"] && shown { $0.state = .watched } == [])
        mark("torrent:1:2", 2)
        mark("torrent:3:1", 3)
        #expect(shown { $0.state = .watched } == ["Old Harbour", "Sea Life"] && shown { $0.state = .unwatched } == ["Garden Route"])
        let choices = TitleFilter.Choices(cards)
        #expect(choices.themes == ["ocean"] && choices.genres == ["Animation", "Drama"] && choices.decades == [2020, 2010, 1970] && choices.languages == ["af", "en"])
    }

    @Test func themesInReplies() throws {
        let movie = MovieDatabaseReply.details(Data(#"{"id":8,"title":"Garden Route","original_language":"af","keywords":{"keywords":[{"id":1,"name":"ocean"}]}}"#.utf8), kind: .movie)
        let show = MovieDatabaseReply.details(Data(#"{"id":7,"name":"Sea Life","keywords":{"results":[]}}"#.utf8), kind: .show)
        #expect(movie?.summary.themes == ["ocean"] && movie?.summary.language == "af" && show?.summary.themes == [])
        #expect(MovieDatabaseReply.keyword(Data(#"{"results":[{"id":1,"name":"ocean floor"},{"id":2,"name":"Ocean"}]}"#.utf8), "ocean") == 2)
        let request = ExploreList.browse(.init(kind: .movie, theme: "ocean", rating: 7, language: "af")).request(page: 1, theme: 2)
        #expect(request.items["with_keywords"] == "2" && request.items["vote_average.gte"] == "7" && request.items["with_original_language"] == "af")
    }
}

@Suite struct CaptionTests {
    @Test func titleEpisodeAndSeries() throws {
        let library = Library([
            download(1, "Sea.Life.S01", [file(1, "Sea.Life.S01/Sea.Life.S01E03.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E04E05.mkv")]),
            download(2, "Garden.Route.2019.1080p", [file(1, "Garden.Route.2019.1080p/Garden.Route.2019.1080p.mkv")]),
        ])
        let catalogue = Catalogue(library, Matches())
        let names = [(3, "The reef"), (4, "Episode 4")].map { EpisodeDetails(number: $0.0, name: $0.1, overview: "") }
        func caption(_ id: String, _ episodes: [EpisodeDetails] = []) throws -> Caption {
            let id = try #require(FileID(id))
            return catalogue.caption(for: try #require(library.videos[id]), episodes: episodes)
        }
        #expect(try caption("torrent:1:1") == Caption(title: "S1 E3", detail: "Sea Life"))
        #expect(try caption("torrent:1:1", names) == Caption(title: "S1 E3 · The reef", detail: "Sea Life"))
        #expect(try caption("torrent:1:2", names) == Caption(title: "S1 E4-5", detail: "Sea Life"))
        #expect(try caption("torrent:2:1") == Caption(title: "Garden Route", detail: "2019"))
        let id = try #require(FileID("torrent:1:1"))
        let video = try #require(library.videos[id])
        #expect(catalogue.name(of: video, episodes: names) == "Sea Life, S1 E3 · The reef")
    }
}
