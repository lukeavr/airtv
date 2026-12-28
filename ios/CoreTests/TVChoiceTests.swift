import Foundation
import Testing
@testable import AirTVCore

struct TVChoiceTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func theMainTVIsUsedUnlessAnotherWasChosenLately() {
        let paired = ["main", "bedroom"]
        #expect(TVChoice.inUse(nil, of: paired, now: start) == "main")
        let choice = TVChoice("bedroom", now: start)
        #expect(TVChoice.inUse(choice, of: paired, now: start.addingTimeInterval(59 * 60)) == "bedroom")
        #expect(TVChoice.inUse(choice, of: paired, now: start.addingTimeInterval(61 * 60)) == "main")
        #expect(TVChoice.inUse(TVChoice("bedroom", isPlaying: true, now: start), of: paired, now: start.addingTimeInterval(3 * 3600)) == "bedroom")
        #expect(TVChoice.inUse(TVChoice("forgotten", now: start), of: paired, now: start) == "main")
        #expect(TVChoice.inUse(choice, of: [], now: start) == nil)
    }

    @Test func onlyVideosFromHereCountOnAnotherTV() {
        var sent = SentVideos()
        sent.follow(from: "someone else's", to: "their next one")
        #expect(sent.files.isEmpty)
        sent.add("episode 1")
        sent.follow(from: "episode 1", to: "episode 2")
        #expect(sent.contains("episode 1") && sent.contains("episode 2"))
        sent.follow(from: "episode 2", to: nil)
        #expect(!sent.contains(nil) && sent.files.count == 2)
        for number in 0..<40 { sent.add("film \(number)") }
        #expect(sent.files.count == 30 && sent.contains("film 39") && !sent.contains("film 0"))
    }
}
