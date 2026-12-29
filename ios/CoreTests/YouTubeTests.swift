import Foundation
import Testing
@testable import AirTVCore

struct YouTubeTests {
    @Test func linksAndIDsAreRead() {
        let id = "aqz-KE-bpKQ"
        for text in [id, " \(id)\n", "https://www.youtube.com/watch?v=\(id)", "youtube.com/watch?app=desktop&v=\(id)", "https://youtu.be/\(id)?si=abc",
                     "https://www.youtube.com/live/\(id)?feature=share", "https://m.youtube.com/watch?v=\(id)", "https://youtube.com/shorts/\(id)"] {
            #expect(YouTubeVideo(text) == YouTubeVideo(id: id), "\(text)")
        }
        #expect(YouTubeVideo("https://youtu.be/\(id)?t=90")?.start == 90)
        #expect(YouTubeVideo("https://www.youtube.com/watch?v=\(id)&t=1h2m3s")?.start == 3723)
        for text in ["", "hello", "https://example.com/watch?v=\(id)", "https://notyoutube.com/watch?v=\(id)", "https://www.youtube.com/@someone", "https://youtu.be/short"] {
            #expect(YouTubeVideo(text) == nil, "\(text)")
        }
    }

    @Test func timesAreRead() {
        #expect(YouTubeVideo.seconds("45s") == 45)
        #expect(YouTubeVideo.seconds("2m") == 120)
        #expect(YouTubeVideo.seconds("-5") == 0)
        #expect(YouTubeVideo.seconds("1x") == 0)
        #expect(YouTubeVideo.seconds("m") == 0)
        #expect(YouTubeVideo.seconds("99999999999999999999s") == 0)
    }

    @Test func answersInSeveralLinesAreRead() {
        let answer = """
        98
        [[0,["c","session-1","",8]]
        ,[1,["S","session-2"]]
        ,[2,["nowPlaying",{"videoId":"aqz-KE-bpKQ","currentTime":"12.5","duration":"634.6","state":"1"}]]
        ]
        15
        [[3,["noop"]]
        ]
        """
        let events = YouTubeEventReader.events(in: answer)
        #expect(events.map(\.name) == ["c", "S", "nowPlaying", "noop"])
        #expect(events[0].text == "session-1" && events[1].text == "session-2" && events[3].number == 3)
        var state = YouTubeState()
        events.forEach { state.take($0) }
        #expect(state == YouTubeState(status: .playing, video: "aqz-KE-bpKQ", position: 12.5, duration: 634.6))
    }

    @Test func aPartialAnswerWaitsForTheRest() {
        var reader = YouTubeEventReader()
        #expect(reader.add("20").isEmpty)
        #expect(reader.add(#"[[4,["onStateChange",{"state":"2","currentTime":"30"}]]"#).isEmpty)
        #expect(reader.add("]").map(\.name) == ["onStateChange"])
        #expect(reader.add("9").isEmpty)
        #expect(reader.add(#"[[5,["x"]]]"#).map(\.number) == [5])
    }

    @Test func theStateFollowsTheTV() {
        var state = YouTubeState(status: .playing, video: "aqz-KE-bpKQ", position: 5, duration: 100)
        state.take(YouTubeEvent(number: 1, name: "onStateChange", values: ["state": "2", "currentTime": "30"]))
        #expect(state.status == .paused && state.position == 30 && state.duration == 100)
        state.take(YouTubeEvent(number: 2, name: "onStateChange", values: ["state": "1081"]))
        #expect(state.status == .advert)
        state.take(YouTubeEvent(number: 3, name: "nowPlaying"))
        #expect(state == YouTubeState())
    }

    @Test func theThemeChangesOnlyItsOwnPartOfTheCookie() {
        #expect(YouTubeSite.preferences("", isDark: true) == "f6=400")
        #expect(YouTubeSite.preferences("tz=UTC&f6=80000&f7=100", isDark: true) == "tz=UTC&f6=400&f7=100")
        #expect(YouTubeSite.preferences("f4=4000000&f6=40000400", isDark: false) == "f4=4000000&f6=40080000")
    }

    @Test func onlyYouTubeGetsTheNameOfSafari() {
        #expect(YouTubeSite.isYouTube("m.youtube.com") == true)
        #expect(YouTubeSite.isYouTube("accounts.google.com") == false)
        #expect(YouTubeSite.isYouTube("accounts.youtube.com") == false)
        #expect(YouTubeSite.isYouTube("notyoutube.com") == nil)
        #expect(YouTubeSite.safari(system: "27.2.1", isPad: false) == "Version/27.2 Mobile/15E148 Safari/604.1")
        #expect(YouTubeSite.safari(system: "27.0", isPad: true) == "Version/27.0 Safari/605.1.15")
    }

    @Test func theDesktopSite() throws {
        let video = try #require(URL(string: "https://m.youtube.com/watch?v=abcdefghi-_&t=5s&app=m"))
        let desktop = try #require(YouTubeSite.address(video, isDesktop: true, position: 61.7))
        #expect(desktop.absoluteString == "https://www.youtube.com/watch?v=abcdefghi-_&t=61s")
        #expect(YouTubeSite.address(desktop, isDesktop: false)?.absoluteString == "https://m.youtube.com/watch?v=abcdefghi-_&t=61s")
        #expect(YouTubeVideo(desktop.absoluteString) == YouTubeVideo(id: "abcdefghi-_", start: 61))
        let short = try #require(URL(string: "https://www.youtube.com/shorts/abcdefghi-_"))
        #expect(YouTubeSite.address(short, isDesktop: false, position: 9)?.absoluteString == "https://m.youtube.com/shorts/abcdefghi-_")
        let signIn = try #require(URL(string: "https://accounts.google.com/signin"))
        #expect(YouTubeSite.address(signIn, isDesktop: true) == nil)
        #expect(YouTubeSite.isDesktop(signIn) == nil)
        #expect(YouTubeSite.isDesktop(video) == false)
        #expect(YouTubeSite.isDesktop(desktop) == true)
        #expect(YouTubeSite.browser(isDesktop: true, system: "27.2", isPad: false).hasSuffix("Version/27.2 Safari/605.1.15"))
        #expect(YouTubeSite.browser(isDesktop: true, system: "27.2", isPad: false).contains("Macintosh"))
        #expect(YouTubeSite.browser(isDesktop: false, system: "27.2", isPad: true).contains("iPad"))
    }

    @Test func aVideoOnAnotherDevice() {
        let video = YouTubeFile(id: "abcdefghi-_")
        #expect(video.file == "youtube:abcdefghi-_")
        #expect(YouTubeFile(file: video.file) == video)
        let live = YouTubeFile(id: "abcdefghi-_", isLive: true)
        #expect(YouTubeFile(file: live.file) == live)
        for text in ["youtube:short", "youtube:abcdefghi-_:other", "youtube:abcdefghi-_:live:", "twitch:abcdefghi-_", "abcdefghi-_"] {
            #expect(YouTubeFile(file: text) == nil)
        }
        // The other kinds of files do not take it for one of theirs.
        #expect(FileID(live.file) == nil)
        #expect(TwitchChannel(file: live.file) == nil)
    }

    @Test func theTVTellsItsQualities() {
        var state = YouTubeState()
        let events = YouTubeEventReader.events(in: """
        [[1,["nowPlaying",{"videoId":"aqz-KE-bpKQ","state":"1"}]]
        ,[2,["onVideoQualityChanged",{"videoId":"aqz-KE-bpKQ","qualityLevel":"1080","availableQualityLevels":"[144,0,1080,720]"}]]
        ,[3,["onVideoQualityChanged",{"videoId":"another1234","qualityLevel":"144"}]]
        ,[4,["onVideoQualityChanged",{"videoId":"aqz-KE-bpKQ","qualityLevel":720,"availableQualityLevels":[0,1080,720,144]}]]
        ]
        """)
        #expect(events.count == 4)
        for event in events.prefix(3) { state.take(event) }
        #expect(state.qualities == [0, 1080, 720, 144])
        #expect(state.quality == 1080)
        state.take(events[3])
        #expect(state.quality == 720)
        #expect(state.qualities == [0, 1080, 720, 144])
        state.take(YouTubeEvent(number: 5, name: "nowPlaying", values: ["videoId": "another1234"]))
        #expect(state.qualities.isEmpty)
        #expect(state.quality == nil)
    }

    @Test func qualitiesHaveTheSameNamesEverywhere() {
        #expect(YouTubeQuality.names(ofWords: ["hd1080", "large", "hd2160", "auto", "unknown"]) == ["Auto", "2160p", "1080p", "480p"])
        #expect(YouTubeQuality.word(ofName: "1080p") == "hd1080")
        #expect(YouTubeQuality.word(ofName: "Auto") == "auto")
        #expect(YouTubeQuality.word(ofName: "999p") == nil)
        #expect(YouTubeQuality.height("hello") == nil)
    }
}
