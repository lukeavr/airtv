import Foundation
import Testing
@testable import AirTVCore

/// Stands in for Trakt: it keeps plays and places as Trakt's documentation describes.
private actor StandIn {
    struct Play {
        var id: Int
        var item: String
        var time: Double
    }

    private(set) var plays: [Play] = []
    private(set) var paused: [String: (id: Int, progress: Double, time: Double)] = [:]
    private(set) var asked: [String] = []
    private(set) var showing: String?
    private var next = 1
    private var changes = 0
    var clock = 0.0
    var refusal: TraktReply?
    /// What Up Next answers: the show, its season, its episode and when it was last watched.
    private var upNext: [(show: Int, season: Int, episode: Int, time: Double)] = []
    private var dropped = 0
    private var hidden: [(show: Int, time: Double)] = []

    func set(clock: Double) { self.clock = clock }
    func refuse(_ reply: TraktReply?) { refusal = reply }
    func add(_ item: String, _ time: Double) {
        plays.append(.init(id: next, item: item, time: time))
        (next, changes) = (next + 1, changes + 1)
    }
    func removePlays() { (plays, changes) = ([], changes + 1) }
    func pause(_ item: String, _ progress: Double, _ time: Double) {
        paused[item] = (next, progress, time)
        (next, changes) = (next + 1, changes + 1)
    }
    func forgetAsked() { asked = [] }
    func setUpNext(_ list: [(show: Int, season: Int, episode: Int, time: Double)]) { upNext = list }
    func drop() { dropped += 1 }
    private var releases: [String: Any] = [:]
    func release(_ path: String, _ time: Double?) { releases[path] = time.map { TraktClient.text($0) as Any } ?? NSNull() }
    func drop(_ show: Int, _ time: Double) { (hidden, dropped) = (hidden + [(show, time)], dropped + 1) }

    private func reply(_ value: Any, _ status: Int = 200) -> TraktReply {
        TraktReply(status: status, data: try! JSONSerialization.data(withJSONObject: value))
    }

    private func describe(_ item: String) -> [String: Any] {
        let parts = item.split(separator: "/")
        let number = Int(parts[0].split(separator: ":")[1])!
        if parts.count == 1 { return ["type": "movie", "movie": ["title": "A", "runtime": 100, "ids": ["trakt": 1, "tmdb": number]]] }
        return ["type": "episode", "show": ["ids": ["tmdb": number]], "episode": ["season": Int(parts[1])!, "number": Int(parts[2])!, "runtime": 50, "ids": [:] as [String: Int]]]
    }

    func answer(_ request: TraktRequest, _ token: String?) -> TraktReply {
        asked.append("\(request.method) \(request.path)")
        if let refusal {
            self.refusal = nil
            return refusal
        }
        let body = request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        guard token == "good" || request.isSignIn else { return TraktReply(status: 401) }
        switch request.path {
        case "sync/last_activities":
            let time = ["watched_at": "\(changes)", "paused_at": "\(changes)"]
            return reply(["movies": time, "episodes": time, "shows": ["hidden_at": NSNull(), "dropped_at": "\(dropped)"] as [String: Any]])
        case "sync/history/movies", "sync/history/episodes":
            let isMovies = request.path.hasSuffix("movies")
            let page = Int(request.query["page"]!)!
            let all = plays.filter { $0.item.hasPrefix("movie") == isMovies }.sorted { $0.time > $1.time }
            // Pages are shorter than asked for, which Trakt allows itself.
            let some = all.dropFirst((page - 1) * 2).prefix(2)
            return reply(some.map { describe($0.item).merging(["id": $0.id, "watched_at": TraktClient.text($0.time)]) { a, _ in a } })
        case "sync/progress/up_next_nitro":
            guard request.query["intent"] == "continue" else { return TraktReply(status: 400) }
            // Two to a page. A finished show has no next episode, and some shows have no number in The Movie Database.
            let odd: [[String: Any]] = [
                ["show": ["title": "Done", "ids": ["tmdb": 70]], "progress": ["last_watched_at": TraktClient.text(1), "next_episode": NSNull()] as [String: Any]],
                ["show": ["title": "No number", "ids": ["trakt": 5]], "progress": ["next_episode": ["season": 1, "number": 1]]],
            ]
            let all = odd + upNext.map { next in
                ["show": ["title": "Show \(next.show)", "ids": ["tmdb": next.show]],
                 "progress": ["last_watched_at": TraktClient.text(next.time), "next_episode": ["season": next.season, "number": next.episode, "title": "A"] as [String: Any]] as [String: Any]]
            }
            return reply(Array(all.dropFirst((Int(request.query["page"]!)! - 1) * 2).prefix(2)))
        case "users/hidden/progress_watched", "users/hidden/dropped":
            let all = request.path.hasSuffix("dropped") ? hidden : []
            return reply(all.dropFirst((Int(request.query["page"]!)! - 1) * 2).prefix(2).map { ["hidden_at": TraktClient.text($0.time), "type": "show", "show": ["ids": ["tmdb": $0.show]]] as [String: Any] })
        case "search/tmdb/7": return reply([["type": "show", "show": ["title": "A", "ids": ["trakt": 70, "tmdb": 7]] as [String: Any]] as [String: Any]])
        case let path where path.hasPrefix("search/tmdb/"): return reply([])
        case let path where path.hasPrefix("shows/70/seasons/"):
            guard let time = releases[path] else { return TraktReply(status: 404) }
            return reply(["season": 1, "number": 5, "first_aired": time] as [String: Any])
        case "sync/playback":
            return reply(paused.map { describe($0.key).merging(["id": $0.value.id, "progress": $0.value.progress, "paused_at": TraktClient.text($0.value.time)]) { a, _ in a } })
        case "sync/history":
            for movie in body["movies"] as? [[String: Any]] ?? [] {
                add("movie:\((movie["ids"] as! [String: Int])["tmdb"]!)", TraktClient.time(movie["watched_at"] as? String)!)
            }
            for show in body["shows"] as? [[String: Any]] ?? [] {
                for season in show["seasons"] as! [[String: Any]] {
                    for episode in season["episodes"] as! [[String: Any]] {
                        add("show:\((show["ids"] as! [String: Int])["tmdb"]!)/\(season["number"]!)/\(episode["number"]!)", TraktClient.time(episode["watched_at"] as? String)!)
                    }
                }
            }
            return reply([:] as [String: Int], 201)
        case "scrobble/start", "scrobble/stop", "scrobble/pause":
            let ids = { (name: String) in ((body[name] as? [String: Any])?["ids"] as? [String: Int])?["tmdb"] }
            let place = body["episode"] as? [String: Int]
            let item = ids("movie").map { "movie:\($0)" } ?? "show:\(ids("show")!)/\(place!["season"]!)/\(place!["number"]!)"
            let progress = body["progress"] as! Double
            if request.path == "scrobble/start" {
                (paused[item], showing) = (nil, item)
                changes += 1
                return reply([:] as [String: Int], 201)
            }
            showing = nil
            if request.path == "scrobble/stop", progress >= 80 { add(item, clock) } else { pause(item, progress, clock) }
            return reply([:] as [String: Int], 201)
        case let path where path.hasPrefix("sync/playback/"):
            paused = paused.filter { "\($0.value.id)" != path.split(separator: "/").last! }
            changes += 1
            return TraktReply(status: 204)
        default: return TraktReply(status: 404)
        }
    }
}

/// An iPad or iPhone with the same library.
private struct Device {
    var positions = Positions()
    var state = TraktState()
    let client: TraktClient
    let merge: TraktMerge

    init(_ trakt: StandIn, _ catalogue: Catalogue) {
        client = TraktClient(clientID: "id", send: { await trakt.answer($0, $1) }, wait: { _ in })
        merge = TraktMerge(catalogue)
    }

    mutating func put(
        _ file: String, _ position: Double, _ watched: Bool, _ time: Double, duration: Double = 6000, marked: Bool = false, device: String = ""
    ) {
        positions.put(.init(
            file: file, title: "", folder: "", position: position, duration: duration, watched: watched,
            marked: marked ? true : nil, changed: time, device: device
        ))
    }

    mutating func sync(everything: Bool = false) async throws {
        try await client.update(&state, "good", everything: everything || state.allRead == nil)
        for record in merge.fromTrakt(state, positions) { positions.put(record) }
        try await client.tell(merge.toTrakt(state, positions), &state, "good")
    }

    mutating func show(_ step: TraktLive.Step, at time: Double) async throws {
        try await client.show(step, "good")
        state.told(step, at: Date(timeIntervalSince1970: time / 1000))
    }

    func watched(_ file: String) -> Bool? { positions.records[file]?.watched }
}

@Suite struct TraktTests {
    private static let hour = 3_600_000.0
    private static let start = 1_700_000_000_000.0
    private static func at(_ hours: Double) -> Double { start + hours * hour }

    private static let library: Library = {
        func file(_ id: Int, _ name: String, _ size: Int64 = 1_000_000_000) -> Download.File { .init(id: id, path: name, size: size) }
        return Library([
            Download(kind: .torrent, id: 1, name: "Sea.Life.S01", added: .now, ready: true, files: [
                file(1, "Sea.Life.S01/Sea.Life.S01E01.mkv"), file(2, "Sea.Life.S01/Sea.Life.S01E02.mkv"), file(3, "Sea.Life.S01/Sea.Life.S01E03E04.mkv"),
            ]),
            Download(kind: .torrent, id: 2, name: "Garden.Route.2019.mkv", added: .now, ready: true, files: [file(1, "Garden.Route.2019.mkv")]),
            Download(kind: .torrent, id: 3, name: "Garden.Route.2019.2160p.mkv", added: .now, ready: true, files: [file(1, "Garden.Route.2019.2160p.mkv", 9_000_000_000)]),
            Download(kind: .torrent, id: 4, name: "Party.mkv", added: .now, ready: true, files: [file(1, "Party.mkv")]),
        ])
    }()

    private static let catalogue: Catalogue = {
        func summary(_ id: TitleID, _ name: String) -> TitleSummary {
            .init(id: id, name: name, originalName: name, overview: "", genres: [], popularity: 1)
        }
        var matches = Matches()
        for (key, id, name) in [("show:sea life:", TitleID(.show, 7), "Sea Life"), ("movie:garden route:2019", TitleID(.movie, 5), "Garden Route")] {
            matches.titles[id] = summary(id, name)
            matches.entries[key] = .init(title: id, time: .now)
        }
        return Catalogue(library, matches)
    }()

    @Test func anAddonsLinkIsAnotherSourceOfTheSameEpisode() {
        var positions = Positions()
        func put(_ file: String, _ position: Double, _ changed: Double, watched: Bool = false) {
            positions.put(.init(file: file, title: "", folder: "", position: position, duration: 1000, watched: watched, changed: changed, device: "x"))
        }
        func shelf(_ catalogue: Catalogue) -> [String] {
            var links: [FileID: Video] = [:]
            for id in positions.records.keys.compactMap({ FileID($0) }) where id.kind == .link {
                links[id] = Video(id: id, title: "", fileName: "", size: 0, added: .now, folder: "", folderName: "")
            }
            return catalogue.shelf(positions, .init(), videos: Self.library.videos, links: links).map(\.id)
        }
        let show = Self.catalogue.card("show:7")!
        let second = FileID("torrent:1:2")!
        put("torrent:1:2", 200, 1)
        put("link:15:100002", 500, 2)
        #expect(show.record(season: 1, episode: 2, positions)?.position == 500)
        #expect(show.start(of: second, season: 1, episode: 2, positions) == 490)
        #expect(shelf(Self.catalogue) == ["link:15:100002"])
        put("torrent:1:2", 600, 3)
        #expect(show.start(of: second, season: 1, episode: 2, positions) == 600)
        #expect(shelf(Self.catalogue) == ["torrent:1:2"])
        // Watched to the end from the addon: the show carries on with the next one, and the older place is gone.
        put("link:15:100002", 950, 4, watched: true)
        #expect(show.start(of: second, season: 1, episode: 2, positions) == 0)
        #expect(show.current(positions) == .init(season: 1, episode: 3) && show.isWatched(.place(.init(season: 1, episode: 2)), positions))
        #expect(shelf(Self.catalogue) == [])
        #expect(show.files(toMark: .place(.init(season: 1, episode: 2)), watched: false, positions).map(\.id) == [second])
        // The other way round, the addon's older place does not come back.
        put("link:15:100001", 300, 5)
        put("torrent:1:1", 950, 6, watched: true)
        #expect(shelf(Self.catalogue) == [])
        #expect(!show.isDone(positions))
        put("link:15:100003", 950, 7, watched: true)
        put("link:15:100004", 950, 8, watched: true)
        #expect(show.isDone(positions))
        let movie = Self.catalogue.card("movie:5")!
        put("link:10:0", 950, 9, watched: true)
        #expect(movie.isDone(positions) && movie.isWatched(.all, positions))
    }

    private let trakt = StandIn()
    private func device() -> Device { Device(trakt, Self.catalogue) }
    private func plays() async -> [String] { await trakt.plays.map(\.item).sorted() }

    @Test func bothWays() async throws {
        await trakt.add("show:7/1/1", Self.at(1))
        await trakt.add("movie:99", Self.at(1))
        var ipad = device()
        ipad.put("torrent:1:2", 6000, true, Self.at(2))
        ipad.put("torrent:4:1", 6000, true, Self.at(2))
        try await ipad.sync()
        #expect(ipad.watched("torrent:1:1") == true && ipad.positions.records["torrent:1:1"]?.changed == Self.at(1))
        // The party is not in The Movie Database, so Trakt never hears of it.
        #expect(await plays() == ["movie:99", "show:7/1/1", "show:7/1/2"])
        #expect(await trakt.plays.last?.time == Self.at(2))
        // Doing it again changes nothing, and asks only once when nothing is new.
        try await ipad.sync()
        await trakt.forgetAsked()
        let before = ipad.positions
        try await ipad.sync()
        #expect(await trakt.asked == ["GET sync/last_activities"])
        #expect(await plays().count == 3 && ipad.positions == before)
    }

    @Test func watchingAgain() async throws {
        var ipad = device()
        ipad.put("torrent:2:1", 5500, true, Self.at(0))
        // The end is saved more than once.
        try await ipad.sync()
        ipad.put("torrent:2:1", 6000, true, Self.at(0.1))
        try await ipad.sync()
        #expect(await plays() == ["movie:5"])
        // Started again: it stays in Continue Watching, although Trakt has it as watched.
        ipad.put("torrent:2:1", 1200, false, Self.at(48))
        await trakt.set(clock: Self.at(48.01))
        for _ in 0..<2 { try await ipad.sync() }
        #expect(ipad.positions.continueWatching.map(\.file) == ["torrent:2:1"])
        #expect(await trakt.paused["movie:5"]?.progress == 20)
        // Another device sees both.
        var phone = device()
        try await phone.sync()
        #expect(phone.positions.continueWatching.map(\.position) == [1200])
        // Finished again: a second play, and the place is gone.
        phone.put("torrent:3:1", 6000, true, Self.at(50))
        try await phone.sync()
        try await ipad.sync()
        #expect(await plays() == ["movie:5", "movie:5"])
        #expect(await trakt.paused.isEmpty)
        #expect(ipad.positions.continueWatching.isEmpty && ipad.watched("torrent:2:1") == true)
    }

    @Test func findingTitles() async throws {
        let client = TraktClient(clientID: "id", send: { request, token in
            #expect(token == nil && request.query["query"] == (request.path.hasSuffix("exact") ? "Sea: Life" : "Sea  Life"))
            return TraktReply(status: 200, data: Data(#"""
            [{"type":"show","score":9,"show":{"title":"Meer","year":2019,"ids":{"trakt":1,"tmdb":7}}},
             {"type":"show","score":8,"show":{"title":"No number","year":2019,"ids":{"trakt":2}}}, 5]
            """#.utf8))
        }, wait: { _ in })
        #expect(try await client.search("Sea: Life", .show, exact: false).map(\.id) == [TitleID(.show, 7)])
        let found = try await client.search("Sea: Life", .show, exact: true)
        #expect(found.map(\.year) == [2019])
        let guess = try #require(Guess(file: "Sea Life S01E01.mkv", path: [], companions: 1))
        // Another name counts only after an exact search, and when nothing else has it.
        #expect(TitleMatch.best(for: guess, in: found) == nil)
        #expect(TitleMatch.byOtherName(for: guess, in: found)?.id.number == 7)
        #expect(TitleMatch.byOtherName(for: guess, in: found + found) == nil)
        let movie = try #require(Guess(file: "Garden Route 2011.mkv", path: [], companions: 1))
        #expect(TitleMatch.byOtherName(for: movie, in: found) == nil)
    }

    @Test func twoDevicesWithTheSameRecord() async throws {
        // The TV gave both devices what was watched on it.
        var (ipad, phone) = (device(), device())
        ipad.put("torrent:1:1", 3000, true, Self.at(1), duration: 3000)
        phone.put("torrent:1:1", 3000, true, Self.at(1), duration: 3000)
        try await ipad.sync()
        try await phone.sync()
        #expect(await plays() == ["show:7/1/1"])
    }

    @Test func marks() async throws {
        await trakt.add("show:7/1/1", Self.at(1))
        var ipad = device()
        // A mark by hand adds a play at the time it was marked, even when Trakt already has an older play.
        ipad.put("torrent:1:1", 0, true, Self.at(5), duration: 0, marked: true)
        ipad.put("torrent:1:2", 0, true, Self.at(5), duration: 0, marked: true)
        try await ipad.sync()
        #expect(await plays() == ["show:7/1/1", "show:7/1/1", "show:7/1/2"])
        #expect(await trakt.plays.last?.time == Self.at(5))
        // Telling Trakt again does not add the same play twice.
        try await ipad.sync()
        #expect(await plays() == ["show:7/1/1", "show:7/1/1", "show:7/1/2"])
        // Not watched is only known here. Trakt keeps its history, and no play is added.
        ipad.put("torrent:1:1", 0, false, Self.at(6), duration: 0)
        try await ipad.sync(everything: true)
        #expect(ipad.watched("torrent:1:1") == false)
        #expect(await plays().count == 3)
        // What is removed on Trakt's site is not added again.
        await trakt.removePlays()
        try await ipad.sync(everything: true)
        #expect(await plays().isEmpty && ipad.watched("torrent:1:2") == true)
    }

    @Test func marksFromTheTVAndHere() {
        var ipad = device()
        // A mark made on the TV waits while the TV tells Trakt itself. A mark made on this device is sent at once.
        ipad.put("torrent:1:1", 0, true, Self.at(1), duration: 0, marked: true, device: "Living room TV")
        ipad.put("torrent:1:2", 0, true, Self.at(1), duration: 0, marked: true, device: "iPad")
        func news(_ minutes: Double, tvSignedIn: Bool = true) -> TraktNews {
            ipad.merge.toTrakt(ipad.state, ipad.positions, now: Self.at(1 + minutes / 60)) { device in
                device != "iPad" && (device != "Living room TV" || tvSignedIn)
            }
        }
        #expect(news(1).plays.map(\.item.key) == ["show:7/1/2"] && news(1).isWaiting && news(1).told["show:7/1/1"] == nil)
        // Without the TV's own sign-in, this device tells Trakt about the mark too.
        #expect(news(1, tvSignedIn: false).plays.map(\.item.key) == ["show:7/1/1", "show:7/1/2"])
        // After the TV has had its time, this device goes ahead.
        #expect(news(11).plays.map(\.item.key) == ["show:7/1/1", "show:7/1/2"])
    }

    @Test func placesFromElsewhere() async throws {
        await trakt.pause("show:7/1/1", 40, Self.at(3))
        await trakt.pause("movie:5", 50, Self.at(3))
        var ipad = device()
        ipad.put("torrent:1:1", 1000, false, Self.at(2), duration: 2000)
        ipad.put("torrent:2:1", 100, false, Self.at(4))
        await trakt.set(clock: Self.at(4.01))
        try await ipad.sync()
        // The place is a share of this file's own length.
        #expect(ipad.positions.records["torrent:1:1"]?.position == 800)
        // Here the iPad was later.
        #expect(ipad.positions.records["torrent:2:1"]?.position == 100)
        #expect(await trakt.paused["movie:5"].map { Int($0.progress) } == 1)
        // Removed from Continue Watching.
        ipad.put("torrent:1:1", 0, false, Self.at(5), duration: 2000)
        try await ipad.sync()
        #expect(await trakt.paused["show:7/1/1"] == nil)
        // A length that is not known here comes from Trakt.
        var phone = device()
        await trakt.pause("show:7/1/2", 40, Self.at(3))
        try await phone.sync()
        #expect(phone.positions.records["torrent:1:2"]?.position == 1200)
    }

    @Test func theNextEpisodeAfterAPlayElsewhere() async throws {
        // A show whose first episode was watched on another device: its next episode joins Continue Watching.
        await trakt.add("show:7/1/1", Self.at(1))
        var ipad = device()
        try await ipad.sync()
        #expect(ipad.positions.continueWatching.map(\.file) == ["torrent:1:2"])
        #expect(ipad.positions.records["torrent:1:2"]?.next == true && ipad.positions.records["torrent:1:2"]?.watched == false)
        // Its place is not sent back to Trakt.
        await trakt.forgetAsked()
        try await ipad.sync()
        #expect(await trakt.asked == ["GET sync/last_activities"])
        // Once the next episode is watched, it leaves.
        ipad.put("torrent:1:2", 6000, true, Self.at(2))
        try await ipad.sync()
        #expect(ipad.positions.continueWatching.isEmpty)
        // A later play moves on to 1/3, which is a two-episode file, so it is not put in Continue Watching.
        await trakt.add("show:7/1/2", Self.at(3))
        try await ipad.sync(everything: true)
        #expect(ipad.positions.continueWatching.isEmpty)
    }

    @Test func readsUpNext() async throws {
        await trakt.setUpNext([(7, 1, 2, Self.at(1)), (8, 2, 5, Self.at(2)), (9, 1, 1, Self.at(3))])
        let ipad = device()
        let found = try await ipad.client.upNext("good")
        #expect(found.map(\.show) == [7, 8, 9] && found[1] == UpNextEpisode(show: 8, name: "Show 8", season: 2, episode: 5, time: Self.at(2)))
        // Reading goes on until an empty page.
        #expect(await trakt.asked.count == 4)
        await #expect(throws: TraktFailure.signedOut) { try await ipad.client.upNext("old") }
    }

    @Test func droppingAShowChangesUpNext() async throws {
        var ipad = device()
        try await ipad.sync()
        let before = ipad.state.changes
        try await ipad.sync()
        #expect(ipad.state.changes == before)
        await trakt.drop()
        try await ipad.sync()
        #expect(ipad.state.changes != before)
    }

    @Test func upNextReplacesTheOwnNextEpisode() async throws {
        await trakt.add("show:7/1/1", Self.at(1))
        let ipad = device()
        var state = ipad.state
        try await ipad.client.update(&state, "good", everything: true)
        #expect(ipad.merge.fromTrakt(state, ipad.positions, knowsNext: true).map(\.file) == ["torrent:1:1"])
    }

    @Test func anEarlierEpisodePlayedLastOverridesUpNext() async throws {
        await trakt.add("show:7/3/3", Self.at(1))
        await trakt.add("show:7/1/11", Self.at(5))
        await trakt.add("show:7/0/1", Self.at(6))
        await trakt.add("show:8/1/1", Self.at(2))
        await trakt.add("show:8/1/2", Self.at(2))
        await trakt.add("movie:5", Self.at(9))
        var ipad = device()
        try await ipad.sync()
        let last = ipad.state.lastPlays
        #expect(last == [7: .init(place: .init(season: 1, episode: 11), time: Self.at(5)), 8: .init(place: .init(season: 1, episode: 2), time: Self.at(2))])
        // The rest of the season, or the next season.
        let listed = next(7, 3, 4, Self.at(1))
        let after = listed.overridden(by: last[7]!, after: .init(season: 1, episode: 12))
        #expect(after.place == .init(season: 1, episode: 12) && after.time == Self.at(5) && after.listed == listed.place)
        #expect(listed.overridden(by: last[7]!, after: .init(season: 2, episode: 1)).place == .init(season: 2, episode: 1))
        // The usual order, a last episode, and one that Trakt has further back change nothing.
        for (place, following) in [((3, 3), (3, 4)), ((3, 9), (3, 10))] {
            let play = ShowPlay(place: .init(season: place.0, episode: place.1), time: Self.at(5))
            #expect(listed.overridden(by: play, after: .init(season: following.0, episode: following.1)) == listed)
        }
        #expect(listed.overridden(by: last[7]!, after: nil) == listed)
        // Marked here, it counts at once, and a later play further on ends it.
        ipad.put("torrent:1:1", 0, true, Self.at(7), marked: true)
        try await ipad.sync()
        #expect(ipad.state.lastPlays[7]?.place == .init(season: 1, episode: 1))
        await trakt.add("show:7/3/4", Self.at(8))
        try await ipad.sync()
        #expect(ipad.state.lastPlays[7]?.place == .init(season: 3, episode: 4))
    }

    @Test func aLaterPlayOvertakesAnEpisodeLeftPartway() async throws {
        var ipad = device()
        // The file with episodes 3 and 4 was left partway, and Trakt does not list the show.
        ipad.put("torrent:1:3", 3000, false, Self.at(3))
        await trakt.add("show:7/1/1", Self.at(7))
        try await ipad.sync()
        let started = Self.catalogue.startedShows(ipad.positions)
        #expect(started == [7: [.init(place: .init(season: 1, episode: 3), time: Self.at(3))]])
        #expect(ipad.state.returns(besides: [7], started: started, dropped: [:], now: Self.at(8)) == [])
        // It has a card already, so neither its age nor dropping the show matters.
        let found = ipad.state.returns(besides: [], started: started, dropped: [7: Self.at(8)], now: Self.at(100_000))
        let next = try #require(found.first?.next("A", after: .init(season: 1, episode: 2)))
        #expect(found.count == 1 && next.place == .init(season: 1, episode: 2) && next.time == Self.at(7) && next.added == true)
        let list = UpNextList(episodes: [next], read: 1)
        #expect(shelf(ipad, list) == ["torrent:1:2 next"])
        // Reaching the one left partway carries on from its place, and so does playing it again.
        let reached = try #require(found.first?.next("A", after: .init(season: 1, episode: 3)))
        #expect(shelf(ipad, .init(episodes: [reached], read: 1)) == ["torrent:1:3"])
        ipad.put("torrent:1:3", 3100, false, Self.at(9))
        #expect(shelf(ipad, list) == ["torrent:1:3"])
        #expect(ipad.state.returns(besides: [], started: Self.catalogue.startedShows(ipad.positions), dropped: [:], now: Self.at(10)) == [])
    }

    @Test func aFinishedShowThatIsStartedAgainReturns() async throws {
        for episode in 1...3 { await trakt.add("show:8/2/\(episode)", Self.at(Double(episode))) }
        await trakt.add("show:9/1/1", Self.at(3))
        var ipad = device()
        try await ipad.sync()
        // Watched in order, nothing returns.
        #expect(ipad.state.returns(besides: [], started: [:], dropped: [:], now: Self.at(4)) == [])
        await trakt.add("show:8/2/1", Self.at(5))
        try await ipad.sync()
        let found = ipad.state.returns(besides: [], started: [:], dropped: [:], now: Self.at(6))
        #expect(found == [.init(show: 8, play: .init(place: .init(season: 2, episode: 1), time: Self.at(5)), furthest: .init(season: 2, episode: 3))])
        #expect(found.first?.next("A", after: .init(season: 2, episode: 3)) != nil)
        // An episode that was never reached can still be to come.
        #expect(found.first?.next("A", after: .init(season: 2, episode: 4)) == nil && found.first?.next("A", after: nil) == nil)
        // Dropping it on Trakt ends it, until a later play. So do 90 days.
        await trakt.drop(8, Self.at(6))
        let dropped = try await ipad.client.dropped("good")
        #expect(dropped == [8: Self.at(6)])
        #expect(ipad.state.returns(besides: [], started: [:], dropped: dropped, now: Self.at(7)) == [])
        await trakt.add("show:8/2/2", Self.at(8))
        try await ipad.sync()
        #expect(ipad.state.returns(besides: [], started: [:], dropped: dropped, now: Self.at(9)).map(\.play.place.episode) == [2])
        #expect(ipad.state.returns(besides: [], started: [:], dropped: [:], now: Self.at(8) + 91 * 86_400_000) == [])
    }

    @Test func whatComesNextAfterTheLastEpisode() async throws {
        await trakt.add("show:7/1/3", Self.at(1))
        await trakt.add("show:7/1/4", Self.at(5))
        // Gone back to, so it is not caught up.
        await trakt.add("show:8/1/2", Self.at(2))
        await trakt.add("show:8/1/1", Self.at(3))
        await trakt.add("show:9/2/1", Self.at(6))
        var ipad = device()
        try await ipad.sync()
        #expect(ipad.state.caughtUp(besides: [], dropped: [:]).map(\.show) == [9, 7])
        #expect(ipad.state.caughtUp(besides: [9], dropped: [7: Self.at(6)]) == [])

        await trakt.release("shows/70/seasons/1/episodes/5", Self.at(50))
        await trakt.release("shows/70/seasons/1/episodes/6", nil)
        #expect(try await ipad.client.release(7, .init(season: 1, episode: 5), "good") == Self.at(50))
        #expect(try await ipad.client.release(7, .init(season: 1, episode: 6), "good") == nil)
        #expect(try await ipad.client.release(7, .init(season: 2, episode: 1), "good") == nil)
        #expect(try await ipad.client.release(9, .init(season: 2, episode: 2), "good") == nil)
    }

    @Test func releaseDates() throws {
        // 5 January 2027, 19:00 in London and 21:00 in Johannesburg.
        let time = try #require(TraktClient.time("2027-01-05T19:00:00.000Z"))
        let (zone, hour) = (try #require(TimeZone(identifier: "Africa/Johannesburg")), 3_600_000.0)
        let release = try #require(Release.upcoming(time: time, day: "2027-01-04", now: time - hour, zone: zone))
        #expect(release.text(zone: zone) == "Releasing on 2027/01/05 at 21:00")
        #expect(!release.isOut(time - 1) && release.isOut(time))
        // Just out still counts, and long out does not.
        #expect(Release.upcoming(time: time, day: nil, now: time + hour) != nil && Release.upcoming(time: time, day: nil, now: time + 25 * hour) == nil)
        // Only the day is known. At 23:30 in London, the next day has begun in Johannesburg.
        let day = try #require(Release.upcoming(time: nil, day: "2027-01-06", now: time, zone: zone))
        #expect(day.text(zone: zone) == "Releasing on 2027/01/06" && !day.isOut(time, zone: zone) && day.isOut(time + 4.5 * hour, zone: zone))
        #expect(Release.upcoming(time: nil, day: "2027-01-04", now: time, zone: zone) == nil)
        let unknown = try #require(Release.upcoming(time: nil, day: nil, now: time))
        #expect(unknown.text() == "Release date not known" && !unknown.isOut(time))
        // A list saved by an earlier version has no dates.
        let old = try JSONDecoder().decode(UpNextEpisode.self, from: Data(#"{"show":7,"name":"","season":1,"episode":2,"time":1}"#.utf8))
        #expect(old.release == nil)
    }

    private func shelf(_ ipad: Device, _ list: UpNextList) -> [String] {
        Self.catalogue.shelf(ipad.positions, list, videos: Self.library.videos).map { item in
            switch item {
            case .video(let video, let isNext): video.id.description + (isNext ? " next" : "")
            case .missing(let next): "missing \(next.show)/\(next.season)/\(next.episode)"
            }
        }
    }

    private func next(_ show: Int, _ season: Int, _ episode: Int, _ time: Double) -> UpNextEpisode {
        UpNextEpisode(show: show, name: "", season: season, episode: episode, time: time)
    }

    @Test func theShelfFollowsUpNext() {
        var ipad = device()
        // A rewatch: everything was watched long ago, and the next episode keeps its mark.
        for file in ["torrent:1:1", "torrent:1:2", "torrent:1:3"] { ipad.put(file, 6000, true, Self.at(1)) }
        var list = UpNextList(episodes: [next(7, 1, 2, Self.at(10)), next(8, 2, 5, Self.at(9))], read: Self.at(10))
        #expect(shelf(ipad, list) == ["torrent:1:2 next", "missing 8/2/5"] && ipad.watched("torrent:1:2") == true)
        // A file with two episodes, and an episode that the library lacks.
        list.episodes![0] = next(7, 1, 4, Self.at(10))
        #expect(shelf(ipad, list).first == "torrent:1:3 next")
        list.episodes![0] = next(7, 1, 5, Self.at(10))
        #expect(shelf(ipad, list).first == "missing 7/1/5")
        // Finished here a moment ago, so Trakt's answer is old.
        list.episodes![0] = next(7, 1, 2, Self.at(10))
        ipad.put("torrent:1:2", 6000, true, Self.at(11))
        #expect(shelf(ipad, list) == ["missing 8/2/5"])
        // Movies that were started take their place among them.
        ipad.put("torrent:2:1", 3000, false, Self.at(9.5))
        #expect(shelf(ipad, list) == ["torrent:2:1", "missing 8/2/5"])
    }

    @Test func eachShowHasOneCard() {
        var ipad = device()
        let list = UpNextList(episodes: [next(7, 1, 2, Self.at(10))], read: Self.at(10))
        // Left partway before the last play elsewhere: the next episode wins.
        ipad.put("torrent:1:1", 3000, false, Self.at(5))
        #expect(shelf(ipad, list) == ["torrent:1:2 next"])
        // Left partway after it.
        ipad.put("torrent:1:1", 3000, false, Self.at(11))
        #expect(shelf(ipad, list) == ["torrent:1:1"])
        // The next episode itself was started, so it carries on from its place.
        ipad.put("torrent:1:2", 2000, false, Self.at(12))
        #expect(shelf(ipad, list) == ["torrent:1:2"])
        var other = device()
        other.put("torrent:1:2", 2000, false, Self.at(5))
        #expect(shelf(other, list) == ["torrent:1:2"])
    }

    @Test func withoutUpNextTheOwnNextEpisodeStays() {
        var ipad = device()
        ipad.positions.put(.init(file: "torrent:1:2", title: "", folder: "", position: 0, duration: 0, watched: false, next: true, changed: Self.at(1), device: "Trakt"))
        #expect(shelf(ipad, UpNextList()) == ["torrent:1:2 next"])
        #expect(shelf(ipad, UpNextList(episodes: [], read: 1)) == [])
    }

    @Test func removedShowsReturnAfterALaterPlay() {
        let ipad = device()
        var list = UpNextList(episodes: [next(7, 1, 2, Self.at(10)), next(8, 1, 1, Self.at(9))], read: 100)
        list.hide(7)
        #expect(shelf(ipad, list) == ["missing 8/1/1"])
        // Another device has the older list and hid the other show.
        var other = UpNextList(episodes: [next(8, 1, 1, Self.at(9))], read: 50)
        other.hide(8)
        var changed = [list.merge(other)]
        #expect(list.read == 100 && shelf(ipad, list) == [])
        changed.append(list.merge(other))
        #expect(changed == [true, false])
        let later = UpNextList(episodes: [next(7, 1, 3, Self.at(12)), next(8, 1, 1, Self.at(9))], read: 200)
        list.merge(later)
        #expect(shelf(ipad, list) == ["torrent:1:3 next"])
        // Signing out forgets everything.
        list.merge(UpNextList(read: 300))
        #expect(list.episodes == nil && list.hidden.isEmpty)
    }

    @Test func almostAtTheEndIsNotAPlay() async throws {
        var ipad = device()
        ipad.put("torrent:2:1", 5100, false, Self.at(1))
        await trakt.set(clock: Self.at(1))
        try await ipad.sync()
        #expect(await plays().isEmpty)
        #expect(await trakt.paused["movie:5"]?.progress == 85)
    }

    @Test func twoEpisodesInOneFile() async throws {
        await trakt.add("show:7/1/3", Self.at(1))
        var ipad = device()
        try await ipad.sync()
        #expect(ipad.watched("torrent:1:3") == nil)
        ipad.put("torrent:1:3", 6000, true, Self.at(9))
        try await ipad.sync()
        #expect(await plays() == ["show:7/1/3", "show:7/1/3", "show:7/1/4"])
    }

    private static let movie = TraktItem(title: .init(.movie, 5))
    private static func look(_ position: Double, _ item: TraktItem = movie) -> TraktLive.Look { .init(item: item, position: position, duration: 6000) }

    @Test func whatPlaysNow() {
        var live = TraktLive()
        let time = Date(timeIntervalSince1970: 0)
        func see(_ look: TraktLive.Look?, _ seconds: Double) -> TraktLive.Step? {
            let step = live.look(look, at: time + seconds)
            if let step { live.told(step, at: time + seconds) }
            return step
        }
        let look = Self.look
        #expect(see(look(100, Self.movie), 0) == nil)
        #expect(see(look(102, Self.movie), 2) == .start(look(102, Self.movie)))
        // While it plays on, and during a short pause, nothing is sent.
        #expect(see(look(1002, Self.movie), 902) == nil)
        #expect(see(nil, 904) == nil)
        #expect(see(look(1004, Self.movie), 906) == nil)
        // A skip.
        #expect(see(look(3000, Self.movie), 908) == nil)
        #expect(see(look(3002, Self.movie), 910) == .start(look(3002, Self.movie)))
        // A pause gives the last place that was seen.
        #expect(see(look(3012, Self.movie), 920) == nil)
        #expect(see(nil, 922) == nil)
        #expect(see(nil, 924) == .pause(look(3012, Self.movie)))
        #expect(see(nil, 926) == nil && live.ending == nil)
        // One video after another.
        _ = (see(look(10, Self.movie), 930), see(look(12, Self.movie), 932))
        let next = TraktItem(title: .init(.show, 7), place: .init(season: 1, episode: 1))
        #expect(see(look(1, next), 934) == nil)
        #expect(see(look(3, next), 936) == .pause(look(12, Self.movie)))
        #expect(see(look(5, next), 938) == .start(look(5, next)))
    }

    @Test func showingWhatPlays() async throws {
        var ipad = device()
        await trakt.pause("movie:5", 10, Self.at(0))
        try await ipad.sync()
        try await ipad.show(.start(Self.look(600)), at: Self.at(1))
        #expect(await trakt.showing == "movie:5")
        // Left halfway: the place is on Trakt already.
        ipad.put("torrent:2:1", 3000, false, Self.at(2))
        await trakt.set(clock: Self.at(2.001))
        try await ipad.show(.pause(Self.look(3000)), at: Self.at(2.001))
        await trakt.forgetAsked()
        try await ipad.sync()
        #expect(await trakt.asked.contains { $0.hasPrefix("POST") } == false)
        #expect(ipad.positions.continueWatching.first?.position == 3000)
        // Finished: one play, and no place at the end.
        try await ipad.show(.start(Self.look(3000)), at: Self.at(3))
        ipad.put("torrent:2:1", 6000, true, Self.at(4))
        await trakt.set(clock: Self.at(4.001))
        try await ipad.show(.pause(Self.look(5990)), at: Self.at(4.001))
        try await ipad.sync()
        #expect(await plays() == ["movie:5"])
        #expect(await trakt.paused.isEmpty)
        // Only looked at again: it stays watched here and on another device.
        try await ipad.show(.start(Self.look(2000)), at: Self.at(9))
        await trakt.set(clock: Self.at(9.01))
        try await ipad.show(.pause(Self.look(2030)), at: Self.at(9.01))
        try await ipad.sync()
        var phone = device()
        try await phone.sync()
        #expect(await trakt.paused.isEmpty)
        #expect(await plays() == ["movie:5"])
        #expect(ipad.watched("torrent:2:1") == true && phone.positions.continueWatching.isEmpty)
    }

    @Test func onlyWhatTraktCanKnow() {
        let item = { (file: String) in TraktMerge.item(for: FileID(file)!, in: Self.catalogue)?.key }
        #expect(item("torrent:2:1") == "movie:5" && item("torrent:1:2") == "show:7/1/2")
        // Two episodes in one file, and a video without a match.
        #expect(item("torrent:1:3") == nil && item("torrent:4:1") == nil)
    }

    @Test func theTVComesFirst() {
        var ipad = device()
        ipad.put("torrent:2:1", 6000, true, Self.at(1))
        ipad.put("torrent:1:1", 0, true, Self.at(1), duration: 0, marked: true)
        func news(_ minutes: Double, _ tvIsSignedIn: Bool = true) -> TraktNews {
            ipad.merge.toTrakt(ipad.state, ipad.positions, now: Self.at(1 + minutes / 60)) { _ in tvIsSignedIn }
        }
        // A play and a mark made on the TV both wait for the TV to tell Trakt. A mark made on this device does not.
        #expect(news(1).plays.isEmpty && news(1).isWaiting && news(1).told["movie:5"] == nil && news(1).told["show:7/1/1"] == nil)
        #expect(!news(1, false).isWaiting && news(1, false).plays.count == 2)
        #expect(news(11).plays.count == 2 && !news(11).isWaiting)
        // Once the TV has told it, nothing is left.
        ipad.state.plays["movie:5"] = Self.at(1) + 900
        #expect(news(11).plays.map(\.item.key) == ["show:7/1/1"])
        var live = TraktLive()
        live.told(.start(Self.look(10)), at: .now)
        live.handedOver()
        #expect(live.ending == nil && live.look(nil, at: .now) == nil)
    }

    @Test func whatIsPlayingWaits() {
        var ipad = device()
        ipad.put("torrent:2:1", 1200, false, Self.at(1))
        #expect(ipad.merge.toTrakt(ipad.state, ipad.positions, playing: ["torrent:2:1"]).told.isEmpty)
        #expect(ipad.merge.toTrakt(ipad.state, ipad.positions).progress.count == 1)
    }

    @Test func refusals() async throws {
        var ipad = device()
        await trakt.refuse(.init(status: 429, retryAfter: 3))
        try await ipad.sync()
        await trakt.refuse(.init(status: 401))
        await #expect(throws: TraktFailure.signedOut) { try await ipad.sync() }
        await trakt.refuse(.init(status: 429, retryAfter: 600))
        await #expect(throws: TraktFailure.busy) { try await ipad.sync() }
        await trakt.refuse(.init(status: 403))
        await #expect(throws: TraktFailure.clientID) { _ = try await ipad.client.code() }
        // A play that could not be sent is sent the next time.
        ipad.put("torrent:2:1", 6000, true, Self.at(1))
        let news = ipad.merge.toTrakt(ipad.state, ipad.positions)
        await trakt.refuse(.init(status: 502))
        await #expect(throws: TraktFailure.busy) { try await ipad.client.tell(news, &ipad.state, "good") }
        try await ipad.sync()
        #expect(await plays() == ["movie:5"])
    }

    @Test func signingIn() async throws {
        let answers = Answers([
            (200, #"{"device_code":"d","user_code":"AB12CD34","verification_url":"https://auth.trakt.tv/activate","expires_in":600,"interval":5}"#),
            (400, ""), (429, ""),
            (200, #"{"access_token":"a","token_type":"bearer","expires_in":604800,"refresh_token":"r","scope":"public","created_at":1}"#),
            (400, #"{"error":"invalid_grant"}"#), (410, ""),
        ])
        let client = TraktClient(clientID: "id", send: { _, _ in await answers.next() }, wait: { _ in })
        let code = try await client.code()
        #expect(code.user == "AB12CD34" && code.address.host() == "auth.trakt.tv")
        let tokens = try #require(try await client.tokens(for: code))
        #expect(tokens.access == "a" && tokens.expires > .now + 600_000)
        await #expect(throws: TraktFailure.signedOut) { try await client.renewed(tokens) }
        #expect(try await client.tokens(for: code) == nil)
    }

    private actor Answers {
        private var all: [(Int, String)]
        init(_ all: [(Int, String)]) { self.all = all }
        func next() -> TraktReply {
            let (status, text) = all.removeFirst()
            return .init(status: status, data: Data(text.utf8))
        }
    }

    @Test func times() {
        #expect(TraktClient.time("2023-11-14T22:13:20.000Z") == 1_700_000_000_000)
        #expect(TraktClient.time("2023-11-14T22:13:20Z") == 1_700_000_000_000)
        #expect(TraktClient.text(1_700_000_000_500) == "2023-11-14T22:13:20.500Z")
        #expect(TraktClient.time("soon") == nil)
    }
}
