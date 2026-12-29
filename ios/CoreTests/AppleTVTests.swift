import Foundation
import Testing
@testable import AirTVCore

@Suite("What only an Apple TV uses") struct AppleTVTests {
    @Test("Messages for Apple's remote service read back as they were written") func packing() throws {
        let long = Opack.array((0..<20).map { .int(Int64($0) * 1000) })
        let message = Opack.fields([
            ("_i", .string("_launchApp")), ("_x", .int(70_000)), ("_t", .int(2)), ("on", .bool(true)), ("level", .double(0.35)),
            ("_c", .fields([("_bundleID", .string("app.airtv.tv")), ("nothing", .null), ("data", .data(Data(repeating: 7, count: 300)))])), ("list", long),
        ])
        let read = try Opack(message.packed)
        #expect(read == message)
        #expect(read["_x"]?.int == 70_000)
        #expect(read["level"]?.number == 0.35)
        #expect(read["_c"]?["data"]?.data?.count == 300)
        #expect(throws: (any Error).self) { try Opack(message.packed.dropLast(3)) }
    }

    @Test("A certificate reads as one, and signs its own content") func certificate() throws {
        var signed = Data()
        let made = SelfSigned.certificate(name: "AirTV", publicKey: Data([4]) + Data(repeating: 9, count: 64), serial: Data(repeating: 0xAB, count: 8)) {
            signed = $0
            return Data([0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01, 0x01])
        }
        #expect(made.first == 0x30)
        // The length covers the rest.
        #expect(Int(made[1]) == 0x82 && Int(made[2]) << 8 + Int(made[3]) == made.count - 4 || Int(made[1]) == 0x81 && Int(made[2]) == made.count - 3)
        #expect(made.range(of: signed) != nil)
    }

    @Test("Matches arrive in parts, and count more than what was found there") func matches() {
        let film = TitleSummary(id: .init(.movie, 1), name: "Film", originalName: "Film", overview: "", genres: [], popularity: 1)
        let other = TitleSummary(id: .init(.movie, 2), name: "Other", originalName: "Other", overview: "", genres: [], popularity: 1)
        var here = Matches()
        here.titles = [film.id: film, other.id: other]
        for index in 0..<450 { here.entries["film \(index)"] = .init(title: index == 7 ? other.id : film.id, time: .now, isChosen: index == 7) }
        let parts = MatchesForTV.parts(here, version: "v", movieKey: "")
        #expect(parts.count == 3)
        #expect(parts.allSatisfy { $0.parts == 3 && $0.titles.contains(film) })
        var there = Matches()
        there.entries["film 7"] = .init(title: film.id, time: .now)
        there.entries["only there"] = .init(title: nil, time: .now)
        for part in parts { there.merge(part) }
        #expect(there.entries.count == 451)
        #expect(there.summary(for: "film 7") == other)
        #expect(MatchesForTV.parts(Matches(), version: "v", movieKey: "").count == 1)
    }

    @Test("Everything goes to an Apple TV as it is") func plan() {
        let sound = [HandoffPlan.Track(codec: "aac", language: "en", name: "", selected: false), .init(codec: "truehd", language: "en", name: "", selected: true)]
        let words = [HandoffPlan.Track(codec: "subrip", language: "en", name: "", selected: false), .init(codec: "hdmv_pgs_subtitle", language: "en", name: "", selected: true)]
        let plan = HandoffPlan(audio: sound, subtitles: words)
        #expect(plan.audio == 1 && plan.subtitle == 1 && plan.notices.isEmpty && !plan.findsSubtitles)
        #expect(HandoffPlan(audio: sound, subtitles: []).subtitle == nil)
    }
}
