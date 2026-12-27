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
        let streams = try StremioRule.parse(reply, addon: "An addon")
        #expect(streams.count == 2)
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
}
