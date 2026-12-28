import Foundation
import Testing
@testable import AirTVCore

struct LocalLibraryTests {
    private let hour = 3_600_000.0

    private func title(_ number: Int, _ name: String, _ kind: Guess.Kind = .movie, themes: [String]? = nil) -> TitleSummary {
        TitleSummary(id: TitleID(kind, number), name: name, originalName: name, year: 2020, overview: "Long text", genres: ["Drama"], popularity: 5, themes: themes)
    }

    @Test func addingAndRemoving() {
        var library = LocalLibrary()
        let sea = title(1, "Sea Life")
        #expect(library.set(sea, isIn: false, now: 1) == nil)
        #expect(library.set(sea, isIn: true, now: hour) != nil)
        #expect(library.set(sea, isIn: true, now: hour + 1) == nil)
        #expect(library.contains(sea.id))
        #expect(library[sea.id]?.summary.genres == ["Drama"])
        #expect(library[sea.id]?.summary.overview == "")
        // The clock was put back, but the newest action still counts as the newest.
        let removed = library.set(sea, isIn: false, now: 5)
        #expect(removed?.isRemoved == true)
        #expect(removed!.changed > hour)
        #expect(library.titles.isEmpty)
        #expect(library.all.count == 1)
    }

    @Test func theLastActionWinsOnEveryDevice() {
        let sea = title(1, "Sea Life")
        var (phone, tv, pad) = (LocalLibrary(), LocalLibrary(), LocalLibrary())
        let added = phone.set(sea, isIn: true, now: hour)!
        for entry in [added] { tv.put(entry); pad.put(entry) }
        let removed = tv.set(sea, isIn: false, now: 2 * hour)!
        // The iPad was away, and sends its old copy first.
        #expect(tv.put(pad.all[0]) == false)
        #expect(pad.put(removed) == true)
        #expect(!pad.contains(sea.id))
        let again = pad.set(sea, isIn: true, now: 3 * hour)!
        #expect(tv.put(again) == true)
        // Messages can arrive in another order.
        #expect(phone.put(again) == true)
        #expect(phone.put(removed) == false)
        #expect(phone.contains(sea.id) && tv.contains(sea.id))
    }

    @Test func aSmallDifferenceBetweenClocksIsNotNews() {
        var library = LocalLibrary()
        var entry = library.set(title(1, "Sea Life"), isIn: true, now: hour)!
        entry.changed += 20
        #expect(library.put(entry) == false)
        entry.changed += 2 * hour
        #expect(library.put(entry) == true)
    }

    @Test func themesArriveLater() {
        var (phone, tv) = (LocalLibrary(), LocalLibrary())
        let sea = title(1, "Sea Life")
        tv.put(phone.set(sea, isIn: true, now: hour)!)
        let learned = phone.learn(sea.id, themes: ["ocean"], language: "en")!
        #expect(phone.learn(sea.id, themes: ["other"], language: nil) == nil)
        #expect(tv.put(learned) == true)
        #expect(tv.put(learned) == false)
        #expect(tv[sea.id]?.themes == ["ocean"] && tv[sea.id]?.language == "en")
    }

    @Test func removedTitlesAreForgottenAfterAYear() {
        var library = LocalLibrary()
        _ = library.set(title(1, "Sea Life"), isIn: true, now: 1)
        _ = library.set(title(2, "Garden"), isIn: true, now: 1)
        _ = library.set(title(2, "Garden"), isIn: false, now: 2)
        library.prune(now: 400 * 24 * hour)
        #expect(library.all.map(\.name) == ["Sea Life"])
    }

    @Test func whatIsSentCanBeRead() throws {
        var library = LocalLibrary()
        _ = library.set(title(1, "Sea Life", .show), isIn: true, now: hour)
        _ = library.set(title(2, "Garden"), isIn: true, now: hour)
        _ = library.set(title(2, "Garden"), isIn: false, now: 2 * hour)
        let data = try JSONEncoder().encode(LocalLibrary.Message(entries: library.all))
        #expect(try JSONDecoder().decode(LocalLibrary.Message.self, from: data).entries == library.all)
        // The LG TV leaves out what it does not know.
        let short = Data(#"{"entries":[{"id":"movie:2","changed":5,"removed":true}]}"#.utf8)
        #expect(try JSONDecoder().decode(LocalLibrary.Message.self, from: short).entries[0].isRemoved)
    }

    @Test func cardsHaveTheFilesOfTorBox() {
        let download = Download(
            kind: .torrent, id: 7, name: "Sea.Life.2020.1080p", added: Date(timeIntervalSince1970: 10), ready: true,
            files: [.init(id: 1, path: "Sea.Life.2020.1080p.mkv", size: 2_000_000_000, infected: false, zipped: false)]
        )
        let files = Library([download])
        let key = Catalogue(files, Matches()).guesses.keys.first!
        var matches = Matches()
        let sea = title(1, "Sea Life")
        matches.titles[sea.id] = sea
        matches.entries[key] = .init(title: sea.id, time: .now)
        let catalogue = Catalogue(files, matches)
        var library = LocalLibrary()
        _ = library.set(sea, isIn: true, now: hour)
        _ = library.set(title(2, "Garden"), isIn: true, now: 2 * hour)
        let cards = library.cards(catalogue)
        #expect(cards.map(\.name) == ["Garden", "Sea Life"])
        #expect(cards.map(\.entries.count) == [0, 1])
        #expect(SortOrder.added.sorted(cards).map(\.name) == ["Garden", "Sea Life"])
        #expect(cards[1].added == Date(timeIntervalSince1970: 3600))
        #expect(catalogue.cards[0].added == Date(timeIntervalSince1970: 10))
        #expect(Catalogue.search("gard", in: cards).map(\.id) == ["movie:2"])
        #expect(!cards[0].isDone(Positions()))
    }
}
