import Foundation
import Testing
@testable import AirTVCore

@Suite struct StremioTests {
    @Test func addresses() {
        #expect(StremioRule.normalize(" https://torrentio.strem.fun/manifest.json/ ") == "https://torrentio.strem.fun")
        #expect(StremioRule.normalize("https://example.com/addon/") == "https://example.com/addon")
        #expect(StremioRule.normalize("https://example.com/addon/manifest.json") == "https://example.com/addon")
        #expect(StremioRule.normalize("http://localhost:7000") == "http://localhost:7000")
        #expect(StremioRule.normalize("ftp://example.com") == nil)
        #expect(StremioRule.normalize("example.com") == nil)
        #expect(StremioRule.normalize("") == nil)
        // A fragment is not part of the address.
        #expect(StremioRule.normalize("https://example.com/a#x") == "https://example.com/a")
    }

    @Test func paths() {
        #expect(StremioRule.streamPath("tmdb:603", kind: .movie, season: nil, episode: nil) == "stream/movie/tmdb:603.json")
        #expect(StremioRule.streamPath("tt0133093", kind: .show, season: 1, episode: 2) == "stream/series/tt0133093:1:2.json")
        #expect(StremioRule.streamPath("tt0133093", kind: .movie, season: nil, episode: nil) == "stream/movie/tt0133093.json")
        #expect(StremioRule.imdbID(" 0133093 ") == "tt0133093")
        #expect(StremioRule.imdbID("tt0133093") == "tt0133093")
        #expect(StremioRule.imdbID("TT0133093") == "TT0133093")
        #expect(StremioRule.imdbID("  ") == nil)
    }

    @Test func hashes() {
        #expect(StremioRule.hexHash("61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9") == "61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9")
        #expect(StremioRule.hexHash("nope") == nil)
        #expect(StremioRule.hash(infoHash: "03dd34fea0ff15a451c1723062a901aa3a0ad458", magnet: nil) == "03dd34fea0ff15a451c1723062a901aa3a0ad458")
        #expect(StremioRule.hash(infoHash: nil, magnet: "magnet:?xt=urn:btih:61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9") == "61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9")
        #expect(StremioRule.hash(infoHash: nil, magnet: "magnet:?xt=urn:btih:ABC") == nil)
        #expect(StremioRule.base32Hex("MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U") == "6162636465666768696a6b6c6d6e6f7071727374")
        #expect(StremioRule.hash(infoHash: nil, magnet: "magnet:?xt=urn:btih:MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U") == "6162636465666768696a6b6c6d6e6f7071727374")
        #expect(StremioRule.base32Hex("short") == nil)
        // Torrentio with a TorBox key answers links, with the hash and file index in the address.
        let link = StremioRule.resolveLink("https://torrentio.strem.fun/resolve/torbox/key/61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9/Film.mkv/2")
        #expect(link?.hash == "61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9")
        #expect(link?.fileIndex == 2)
        #expect(StremioRule.resolveLink("https://example.com/video.mp4") == nil)
        #expect(StremioRule.resolveLink("https://example.com/resolve/realdebrid/key/61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9/Film.mkv/1") == nil)
    }

    @Test func magnet() {
        let magnet = StremioRule.magnetLink(hash: "61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9", name: "The Matrix.mkv", trackers: ["udp://tracker.opentrackr.org:1337/announce"])
        #expect(magnet.hasPrefix("magnet:?"))
        #expect(magnet.contains("xt=urn:btih:61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9"))
        #expect(magnet.contains("dn=The+Matrix.mkv"))
        #expect(magnet.contains("tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337%2Fannounce"))
        // The default trackers are used when the addon names none.
        let plain = StremioRule.magnetLink(hash: "03dd34fea0ff15a451c1723062a901aa3a0ad458", name: "", trackers: StremioRule.defaultTrackers)
        #expect(plain.contains("tr=udp"))
        #expect(!plain.contains("dn="))
    }

    @Test func streams() throws {
        let reply = Data(#"""
        {"streams":[
          {"title":"Direct link","url":"https://example.com/video.mp4"},
          {"name":"Addon\n1080p","title":"Film 1080p\n👤 7 💾 1.5 GB","infoHash":"61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9","fileIdx":1,"behaviorHints":{"filename":"Film.1080p.mkv"}},
          {"name":"Magnet only","title":"Film","magnet":"magnet:?xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458"},
          {"name":"","title":""}
        ]}
        """#.utf8)
        var streams = try StremioRule.parse(reply, addon: "An addon")
        #expect(streams.count == 3)
        let direct = streams.removeFirst()
        #expect(direct.link == "https://example.com/video.mp4" && direct.hash.isEmpty && direct.service == nil)
        #expect(streams[0].hash == "61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9")
        #expect(streams[0].title == "Film 1080p")
        #expect(streams[0].quality == "1080p")
        #expect(streams[0].seeders == 7)
        #expect(streams[0].size == 1_500_000_000)
        #expect(streams[0].fileIndex == 1)
        #expect(streams[0].fileName == "Film.1080p.mkv")
        #expect(streams[0].addon == "An addon")
        #expect(streams[0].magnet.contains("xt=urn:btih:61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9"))
        #expect(streams[0].magnet.contains("tr=udp"))
        #expect(streams[1].magnet == "magnet:?xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458")
        #expect(streams[1].size == nil)
        #expect(streams[1].seeders == nil)
        #expect(streams[1].fileIndex == nil)
        #expect(throws: StremioError.badReply) { try StremioRule.parse(Data("{}".utf8)) }
        #expect(throws: StremioError.badReply) { try StremioRule.parse(Data("no".utf8)) }
        // The addon's own trackers are used when it names them.
        let tracked = try StremioRule.parse(Data(#"{"streams":[{"title":"Film","infoHash":"03dd34fea0ff15a451c1723062a901aa3a0ad458","sources":["tracker:udp://a.example:1/announce","dht:abc"]}]}"#.utf8))
        #expect(tracked[0].magnet.contains("tr=udp%3A%2F%2Fa.example%3A1%2Fannounce"))
        #expect(!tracked[0].magnet.contains("opentrackr"))
        // A debrid resolve link is a torrent too; its hash and index come from the address.
        let linked = try StremioRule.parse(Data(#"{"streams":[{"name":"[TB+] Torrentio\n4k HDR","title":"Film 2160p\n👤 3 💾 9 GB","url":"https://torrentio.strem.fun/resolve/torbox/key/03dd34fea0ff15a451c1723062a901aa3a0ad458/Film.2160p.mkv/1/Film.2160p.mkv"},{"name":"Torrentio\nTB error","title":"Invalid TorBox ApiKey/Token!","url":"https://torrentio.strem.fun/videos/failed_access_v3.mp4"}]}"#.utf8), addon: "Torrentio")
        #expect(linked.count == 1)
        #expect(linked[0].hash == "03dd34fea0ff15a451c1723062a901aa3a0ad458")
        #expect(linked[0].fileIndex == 1)
        #expect(linked[0].magnet.contains("xt=urn:btih:03dd34fea0ff15a451c1723062a901aa3a0ad458"))
    }

    @Test func languagesAndSubtitles() throws {
        // Languages are the last line of Torrentio's title; the app shows three, then counts the rest.
        #expect(StremioRule.streamLanguages("Film\n👤 5 💾 1 GB ⚙️ x\n🇬🇧 / 🇷🇺") == ["🇬🇧", "🇷🇺"])
        #expect(StremioRule.streamLanguages("Film\n👤 5 💾 1 GB ⚙️ x\nMulti Audio / 🇬🇧 / 🇮🇹 / 🇵🇹 / 🇰🇷 / 🇨🇳") == ["Multi Audio", "🇬🇧", "🇮🇹", "🇵🇹", "🇰🇷", "🇨🇳"])
        #expect(StremioRule.streamLanguages("Film 2160p\n👤 5 💾 1 GB ⚙️ x").isEmpty)
        #expect(StremioRule.streamLanguages("just a filename.mkv").isEmpty)
        #expect(StremioRule.languageLine(["🇬🇧"]) == "🇬🇧")
        #expect(StremioRule.languageLine(["🇬🇧", "🇷🇺", "🇮🇹", "🇫🇷"]) == "🇬🇧 🇷🇺 🇮🇹 +1")
        #expect(StremioRule.languageLine([]) == "")
        // A subtitle mark only when Torrentio with TorBox names the file's OpenSubtitles hash.
        #expect(StremioRule.hasSubtitles(["videoHash": "abc123"]))
        #expect(!StremioRule.hasSubtitles(["filename": "Film.mkv"]))
        #expect(!StremioRule.hasSubtitles(["videoHash": "  "]))
        let marked = try StremioRule.parse(Data(#"{"streams":[{"name":"Torrentio\n4k HDR","title":"Film 2160p\n👤 5 💾 9 GB\n🇬🇧 / 🇷🇺 / 🇮🇹 / 🇫🇷","infoHash":"61065EA115B7CC3E8DB9FB5AB1F6F327F08BD1C9","behaviorHints":{"videoHash":"abc"}},{"name":"Torrentio\n1080p","title":"Film 1080p\n👤 3 💾 2 GB","infoHash":"03dd34fea0ff15a451c1723062a901aa3a0ad458"}]}"#.utf8))
        #expect(marked[0].languages == ["🇬🇧", "🇷🇺", "🇮🇹", "🇫🇷"])
        #expect(marked[0].subtitles)
        #expect(marked[1].languages.isEmpty)
        #expect(!marked[1].subtitles)
    }

    @Test func qualityAndSize() {
        #expect(Title.quality(of: "The.Matrix.1999.2160p.HDR.TrueHD.Atmos") == "4K, HDR, Atmos")
        #expect(Title.quality(of: "2160p DV Remux") == "4K, Dolby Vision, Remux")
        #expect(StremioRule.seeders("👤 120") == 120)
        #expect(StremioRule.seeders("Seeders: 12") == 12)
        #expect(StremioRule.seeders("nothing") == nil)
        #expect(StremioRule.size("💾 18.45 GB", nil) == 18_450_000_000)
        #expect(StremioRule.size("size: 2.5 TB", nil) == 2_500_000_000_000)
        #expect(StremioRule.size("nothing", nil) == nil)
        #expect(StremioRule.size("💾 1 GB", NSNumber(value: 1234)) == 1234)
    }

    @Test func pickingTheVideo() {
        func file(_ id: Int, _ path: String, _ size: Int64, infected: Bool = false, zipped: Bool = false) -> TorBoxReply.RawFile {
            .init(id: id, path: path, size: size, infected: infected, zipped: zipped)
        }
        let files = [
            file(0, "Read me.txt", 10),
            file(1, "sample.mkv", 100_000_000),
            file(2, "Film.720p.mkv", 2_000_000_000),
            file(3, "Film.1080p.mkv", 4_000_000_000),
            file(4, "Film.1080p.srt", 1_000),
            file(5, "Film.1080p.zip", 5_000_000_000, zipped: true),
            file(6, "Film.1080p.infected.mkv", 6_000_000_000, infected: true),
        ]
        #expect(StremioRule.pickVideo(from: files, index: nil)?.id == 3)
        #expect(StremioRule.pickVideo(from: files, index: 2)?.id == 2)
        #expect(StremioRule.pickVideo(from: files, index: nil, fileName: "Film.720p.mkv")?.id == 2)
        #expect(StremioRule.pickVideo(from: files, index: nil, fileName: "Folder/Film.720p.mkv")?.id == 2)
        #expect(StremioRule.pickVideo(from: files, index: 5)?.id == 3, "a zipped file is skipped")
        #expect(StremioRule.pickVideo(from: files, index: 6)?.id == 3, "an infected file is skipped")
        #expect(StremioRule.pickVideo(from: [file(1, "sample.mkv", 100_000_000)], index: nil)?.id == 1, "a sample is used when it is all there is")
        #expect(StremioRule.pickVideo(from: [file(1, "Read me.txt", 10)], index: nil) == nil)
    }

    private static let hash = "61065ea115b7cc3e8db9fb5ab1f6f327f08bd1c9"

    private func parse(_ streams: [[String: Any]], _ addon: String) throws -> [StremioStream] {
        try StremioRule.parse(JSONSerialization.data(withJSONObject: ["streams": streams]), addon: addon)
    }

    @Test func otherAddonsShowTheSameThings() throws {
        // MediaFusion with a TorBox key: the hash is in its link, so AirTV can add the torrent by itself.
        let fusion = try parse([
            ["name": "MediaFusion 🧲 TRB ⚡️ 1080p", "description": "🎨 HDR10 📺 WEB-DL 🎞️ hevc\n📦 4.2 GB 👤 31\n🌐 English + Hindi\n🔗 Sample source",
             "url": "https://fusion.example/streaming_provider/D-sample/playback/torbox/\(Self.hash)/1/2", "behaviorHints": ["filename": "Sample.Show.S01E02.1080p.mkv"]],
            ["name": "MediaFusion 🧲 TRB ⏳ 720p", "description": "📦 1 GB", "url": "https://fusion.example/streaming_provider/D-sample/playback/torbox/T-sample"],
            ["name": "MediaFusion 🧲 RD ⚡️ 1080p", "description": "📦 1 GB", "url": "https://fusion.example/streaming_provider/D-sample/playback/realdebrid/\(Self.hash)"],
        ], "MediaFusion")
        #expect(fusion.map(\.hash) == [Self.hash, "", ""])
        #expect(fusion.map { $0.link == nil } == [true, false, false])
        #expect(fusion.map(\.service) == [.torbox, .torbox, .realdebrid])
        #expect(fusion.map(\.waits) == [false, true, false])
        #expect(fusion[0].title == "Sample.Show.S01E02.1080p.mkv" && fusion[0].quality == "1080p, HDR")
        #expect(fusion[0].seeders == 31 && fusion[0].size == 4_200_000_000 && fusion[0].languages == ["🇬🇧", "🇮🇳"])
        // AIOStreams, in its standard look and in the one after Google Drive.
        let link = "https://aio.example/api/v1/debrid/playback/sample/-/sample/sample/Film.mkv"
        let aio = try parse([
            ["name": "[TB+] AIOStreams 2160p\nHDR", "description": "Film.2160p.mkv\n💾9 GB 👤4 ⚙️Sample\n🇬🇧 / 🇫🇷 Subs / 🇬🇧 / 🇪🇸", "url": link,
             "behaviorHints": ["filename": "Film.2160p.mkv", "videoSize": 9_000_000_000]],
            ["name": "[RD⏳] AIOStreams 1080p", "description": "🎥 WEB-DL\n📦 3 GB 👥 8\n🌎 English | Dual Audio | Unknown 📝 English | Dutch\n📁 Film.1080p.mkv", "url": link,
             "behaviorHints": ["filename": "Film.1080p.mkv"]],
        ], "AIOStreams")
        #expect(aio.map(\.title) == ["Film.2160p.mkv", "Film.1080p.mkv"] && aio.map(\.quality) == ["4K, HDR", "1080p"])
        #expect(aio.map(\.languages) == [["🇬🇧", "🇫🇷"], ["🇬🇧", "Dual Audio"]] && aio.map(\.subtitles) == [true, true])
        #expect(aio.map(\.service) == [.torbox, .realdebrid] && aio.map(\.waits) == [false, true] && aio.map(\.seeders) == [4, 8])
        // Comet.
        let comet = try parse([["name": "[RD⚡] Comet 1080p", "description": "📄 Film.1080p.mkv\n📹 hevc\n👤 12 💾 2.5 GB 🔎 Sample\n🇬🇧/🌎", "url": "https://comet.example/x/playback/\(Self.hash)/0/1/n/n"]], "Comet")[0]
        #expect(comet.title == "Film.1080p.mkv" && comet.service == .realdebrid && comet.seeders == 12 && comet.languages == ["🇬🇧", "Multi Audio"])
        #expect(StremioRule.streamLanguages("Quality: WEB-DL\nName: Film.mkv\nSize: 2 GB | Source: x\nLanguages: English, Italian | Subtitles: English") == ["🇬🇧", "🇮🇹"])
        #expect(!StremioRule.hasSubtitles([:], "Film\nMulti Subs / 🇬🇧"), "Multi Subs is one of Torrentio's languages")
        #expect(try parse([["name": "Addon 1.2 TB", "title": "Film", "url": link]], "Addon")[0].service == nil, "a size is not TorBox's short name")
        #expect(StremioRule.normalize("stremio://aio.example/stremio/sample%2Fsettings/manifest.json") == "https://aio.example/stremio/sample%2Fsettings")
    }

    @Test func whatIsWrongIsNoStream() throws {
        let body = try JSONSerialization.data(withJSONObject: ["streams": [
            ["name": "[❌] AIOStreams", "description": "The key for TorBox is not right.", "externalUrl": "https://github.com/"],
            ["name": "Torrentio\nRD error", "title": "Invalid RealDebrid ApiKey/Token!", "url": "https://torrentio.strem.fun/videos/failed_access_v3.mp4"],
            ["name": "📊 Statistics", "description": "12 streams in 3 s", "externalUrl": "stremio:///"],
            ["name": "Newsgroups", "description": "Film", "nzbUrl": "https://example.com/film.nzb"],
            ["name": "Needs headers", "description": "Film", "url": "https://example.com/film.mkv", "behaviorHints": ["proxyHeaders": ["request": ["Referer": "x"]]]],
        ]])
        #expect(try StremioRule.parse(body).isEmpty)
        #expect(StremioRule.notes(body) == ["The key for TorBox is not right.", "Invalid RealDebrid ApiKey/Token!", "2 streams are of a kind that AirTV cannot play."])
    }

    @Test func theListAsAddonsAnswer() {
        func stream(_ title: String, _ quality: String, seeders: Int? = nil, size: Int64? = nil, service: DebridService? = nil, waits: Bool = false) -> StremioStream {
            StremioStream(addon: "A", title: title, quality: quality, seeders: seeders, size: size, link: "https://x/\(title)", service: service, waits: waits)
        }
        var list = StreamList([("https://one", "Comet"), ("https://two", "Comet"), ("https://three", "")])
        #expect(list.answers.map(\.name) == ["Comet", "Comet 2", "three"])
        #expect(list.waiting(.init()) == "Waiting for 3 addons…" && list.nothing(.init()) == nil)
        list.take("https://one", [
            stream("none", ""), stream("late", "4K, HDR", waits: true), stream("full", "1080p", seeders: 900, service: .torbox), stream("small", "4K", size: 1),
            stream("large", "4K, HDR", size: 9), stream("seeded", "4K", seeders: 1, service: .realdebrid),
        ], [])
        #expect(list.rows(.init()).map(\.stream.title) == ["seeded", "large", "small", "full", "none", "late"])
        #expect(list.waiting(.init()) == "Waiting for Comet 2 and three…")
        list.take("https://two", [stream("other", "720p", service: .realdebrid)], ["Comet: Something."])
        #expect(list.services(.init()) == [.torbox, .realdebrid])
        #expect(list.rows(.init(service: .realdebrid)).map(\.stream.title) == ["seeded", "other"])
        #expect(list.rows(.init(service: .realdebrid, addon: "https://two")).map(\.addon) == ["Comet 2"])
        #expect(list.problems(.init(addon: "https://one")).isEmpty && list.problems(.init()).count == 1)
        #expect(list.nothing(.init(service: .torbox, addon: "https://two")) == nil, "the addon says what is wrong")
        list.take("https://three", [], [])
        #expect(list.nothing(.init(addon: "https://three")) == "Nothing matches these filters.")
        #expect(list.rows(.init(addon: "https://removed")).count == 7, "an addon that is gone does not hide everything")
        #expect(list.next(from: "A", .init())?.title == "seeded" && list.next(from: "B", .init()) == nil)
    }

    @Test func linkedTitles() throws {
        let movie = FileID(linked: TitleID(.movie, 603), nil)
        #expect(movie.description == "link:1206:0" && movie.linkedTitle == TitleID(.movie, 603) && movie.linkedPlace == nil)
        let episode = FileID(linked: TitleID(.show, 7), .init(season: 2, episode: 13))
        #expect(episode.description == "link:15:200013" && FileID("link:15:200013") == episode)
        #expect(episode.linkedTitle == TitleID(.show, 7) && episode.linkedPlace == .init(season: 2, episode: 13))
        #expect(FileID("torrent:1:2")?.linkedTitle == nil && !FileID.Kind.torBox.contains(.link))

        // Continue Watching has one card for the show, and Trakt hears which episode it was.
        func video(_ id: FileID) -> Video { Video(id: id, title: "Sea Life", fileName: "", size: 0, added: .now, folder: "link:15", folderName: "Sea Life") }
        let earlier = FileID(linked: TitleID(.show, 7), .init(season: 2, episode: 12))
        let links = [movie: video(movie), episode: video(episode), earlier: video(earlier)]
        var positions = Positions()
        for (file, time) in [(movie, 1.0), (earlier, 2), (episode, 3)] {
            positions.put(.init(file: file.description, title: "", folder: "", position: 100, duration: 1000, watched: false, changed: time, device: "x"))
        }
        let catalogue = Catalogue()
        #expect(catalogue.shelf(positions, .init(), videos: [:], links: links).map(\.id) == [episode.description, movie.description])
        let next = UpNextEpisode(show: 7, name: "Sea Life", season: 2, episode: 14, time: 9)
        #expect(catalogue.shelf(positions, .init(episodes: [next], read: 1), videos: [:], links: links).map(\.id) == ["next:7", movie.description])
        #expect(catalogue.name(of: video(episode)) == "Sea Life, S2 E13" && catalogue.name(of: video(movie)) == "Sea Life")
        positions.put(.init(file: episode.description, title: "", folder: "", position: 990, duration: 1000, watched: true, changed: 4, device: "x"))
        let news = TraktMerge(catalogue, links: Array(links.values)).toTrakt(TraktState(), positions)
        #expect(news.plays.map(\.item) == [TraktItem(title: TitleID(.show, 7), place: .init(season: 2, episode: 13))])
    }
}
