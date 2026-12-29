@testable import AirTVCore
import Foundation
import Testing

/// Every key and address here is made up.
@Suite("Exporting and importing settings")
struct BackupTests {
    private struct Source: Codable, Equatable { var id: String; var link: String? }

    private static let movie = TitleSummary(
        id: TitleID(.movie, 603), name: "Made-up \"Movie\"", originalName: "Made-up", year: 1999, overview: "Two\nlines", genres: ["Drama"], rating: 8,
        poster: "/a.jpg", backdrop: nil, popularity: 1, language: "en", themes: ["test"]
    )

    private var full: Backup<Source> {
        var backup = Backup<Source>()
        backup.keys = .init(torBox: "made-up-box", theMovieDatabase: "made-up-films", traktClientID: "made-up-client")
        backup.addons = [.init(name: "Sample", address: "https://addon.example/settings/manifest.json")]
        backup.settings = .init(audioLanguage: "en", subtitleLanguage: "", youTube: true, streamFilter: StreamFilter(service: .realdebrid))
        backup.appearance = .init(accent: "teal", usesWallpaper: true)
        backup.localLibrary = [LocalEntry(Self.movie, changed: 1000)]
        backup.watching = [record("torrent:1:2", changed: 5000), record("link:1206:0", changed: 6000)]
        backup.upNext = UpNextList(episodes: [], read: 10, hidden: ["7": 3])
        backup.trakt = .init(account: "someone", told: ["movie:603": 5000])
        backup.sources = ["link:1206:0": Source(id: "movie:603", link: "https://addon.example/play")]
        backup.tracks = ["folder": FolderTracks(audio: TrackMemory(language: "en", name: "Main"), subtitles: .off)]
        var matches = Matches()
        matches.useNewestRules()
        matches.titles[Self.movie.id] = Self.movie
        matches.entries["made-up"] = .init(title: Self.movie.id, time: Date(timeIntervalSince1970: 100), isChosen: true)
        backup.titles = matches
        backup.picture = Data([1, 2, 3, 250])
        return backup
    }

    private func record(_ file: String, changed: Double) -> PositionRecord {
        PositionRecord(file: file, title: "A", folder: "B", position: 70, duration: 100, watched: false, changed: changed, device: "iPad")
    }

    private func text(_ backup: Backup<Source>) throws -> String { String(decoding: try backup.text(), as: UTF8.self) }
    private func read(_ text: String) throws -> Backup<Source> { try Backup<Source>(file: Data(text.utf8)) }

    @Test("Everything comes back as it was")
    func roundTrip() throws {
        let (old, new) = (full, try read(try text(full)))
        #expect(new.keys == old.keys)
        #expect(new.addons == old.addons)
        #expect(new.settings == old.settings)
        #expect(new.appearance == old.appearance)
        #expect(new.localLibrary == old.localLibrary)
        #expect(new.watching == old.watching)
        #expect(new.upNext == old.upNext)
        #expect(new.trakt == old.trakt)
        #expect(new.sources == old.sources)
        #expect(new.tracks == old.tracks)
        #expect(new.titles == old.titles)
        #expect(new.picture == old.picture)
        #expect(new.parts.map(\.part) == BackupPart.allCases)
        #expect(new.parts.first?.detail == "TorBox, The Movie Database, Trakt")
    }

    @Test("The file is plain text, with the warning and the keys at the top and each key on its own line")
    func readable() throws {
        let lines = try text(full).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(lines.prefix(6).contains { $0.contains("This file holds your keys") })
        #expect(lines.firstIndex(of: "\"traktClientID\" : \"made-up-client\"")! < 12)
        #expect(lines.contains("\"address\" : \"https://addon.example/settings/manifest.json\","))
        #expect(try JSONSerialization.jsonObject(with: full.text()) is [String: Any])
    }

    @Test("A key can be swapped by hand, also in Notepad and with a comma too many")
    func edited() throws {
        let changed = try text(full).replacingOccurrences(of: "\"made-up-client\"", with: "\" another-client \",")
        #expect(try read(changed).keys?.traktClientID == "another-client")
        #expect(try read("\u{FEFF}" + changed.replacingOccurrences(of: "\n", with: "\r\n")).keys?.traktClientID == "another-client")
    }

    @Test("Parts and keys can be left out, and an empty key changes nothing")
    func partial() throws {
        let some = try read(#"{ "airTV": { "version": 1 }, "keys": { "torBox": "", "traktClientID": "made-up" }, "somethingNew": 5 }"#)
        #expect(some.keys == .init(traktClientID: "made-up"))
        #expect(some.parts.map(\.part) == [.keys])
        #expect(try read(#"{ "airTV": { "version": 1 } }"#).parts.isEmpty)
    }

    @Test("Says what is wrong with a file")
    func problems() throws {
        #expect(throws: BackupProblem.notAirTV) { try read("hello") }
        #expect(throws: BackupProblem.notAirTV) { try read(#"{ "keys": {} }"#) }
        #expect(throws: BackupProblem.notAirTV) { try read("[1]") }
        #expect(throws: BackupProblem.notAirTV) { try Backup<Source>(file: Data([0xFF, 0xD8, 0x00])) }
        #expect(throws: BackupProblem.newer) { try read(#"{ "airTV": { "version": 2 } }"#) }
        #expect(throws: BackupProblem.section("addons")) { try read(#"{ "airTV": { "version": 1 }, "addons": [{ "name": "No address" }] }"#) }
        #expect(throws: BackupProblem.broken(line: 3)) { try read("{ \"airTV\": { \"version\": 1 },\n\"keys\": {\n\"torBox\" \"made-up\" } }") }
    }

    @Test("Finds the line of a mistake made while editing")
    func lines() throws {
        func line(_ text: String) -> Int? {
            var check = SyntaxCheck(text)
            return check.firstProblem()
        }
        let good = try text(full)
        #expect(line(good) == nil)
        #expect(line("\u{FEFF}" + good) == nil)
        #expect(line("{ \"a\": [1, -2.5e3, true, null,], }") == nil)
        let number = good.components(separatedBy: "\n").firstIndex { $0.contains("made-up-box") }! + 1
        // Without the closing quotation mark, and without the opening one.
        #expect(line(good.replacingOccurrences(of: "made-up-box\"", with: "made-up-box")) == number)
        #expect(line(good.replacingOccurrences(of: "\"made-up-box", with: "made-up-box")) == number)
        // A missing comma shows at the start of the next line.
        #expect(line(good.replacingOccurrences(of: "\"made-up-films\",", with: "\"made-up-films\"")) == number)
        #expect(line(String(good.dropLast(4))) != nil)
        #expect(line("") == 1)
    }

    @Test("Imported titles are added, also ones that were removed here since, and nothing is removed")
    func library() {
        var library = LocalLibrary()
        _ = library.set(Self.movie, isIn: true, now: 2000)
        _ = library.set(Self.movie, isIn: false, now: 3000)
        var (other, gone) = (LocalEntry(Self.movie, changed: 1500), LocalEntry(removed: TitleID(.show, 9), changed: 1))
        other.id = TitleID(.show, 7)
        gone.name = "Gone"
        let new = library.restore([LocalEntry(Self.movie, changed: 1000), other, gone], now: 9000)
        #expect(new.map(\.changed) == [9000, 1500])
        #expect(library.titles.count == 2)
        #expect(library.restore(new, now: 10_000).isEmpty)
    }

    @Test("A title chosen by hand here stays, and one from the file comes before a guess")
    func matches() {
        func entry(_ number: Int?, _ isChosen: Bool) -> Matches.Entry { .init(title: number.map { TitleID(.movie, $0) }, time: .distantPast, isChosen: isChosen) }
        var (here, file) = (Matches(), Matches())
        here.entries = ["a": entry(1, true), "b": entry(1, false), "c": entry(1, false), "d": entry(nil, false)]
        file.entries = ["a": entry(2, true), "b": entry(2, true), "c": entry(2, false), "d": entry(2, false), "e": entry(nil, false)]
        here.restore(file)
        #expect(["a", "b", "c", "d"].map { here.entries[$0]?.title?.number } == [1, 2, 1, 2])
        #expect(here.entries["e"] == nil)
    }
}
