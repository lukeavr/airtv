import Foundation
import Testing
@testable import AirTVCore

@Suite struct TwitchTests {
    @Test func channels() {
        for text in ["Sample_1", " @sample_1 ", "https://www.twitch.tv/Sample_1", "twitch.tv/sample_1?x=1", "https://m.twitch.tv/sample_1/videos"] {
            #expect(TwitchChannel(text)?.name == "sample_1")
        }
        for text in ["", "two words", "https://example.com/sample", "twitch.tv/", String(repeating: "a", count: 26)] { #expect(TwitchChannel(text) == nil) }
        #expect(TwitchChannel("sample")?.file == "twitch:sample")
        #expect(TwitchChannel(file: "twitch:sample")?.name == "sample")
        #expect(TwitchChannel(file: "twitch:Sample") == nil)
        #expect(TwitchChannel(file: "torrent:1:2") == nil)
        // It must never be taken for a file in TorBox.
        #expect(FileID("twitch:sample") == nil)
    }

    @Test func site() throws {
        let read = { (text: String) in URL(string: text).flatMap { TwitchChannel(site: $0) }?.name }
        #expect(read("https://m.twitch.tv/Sample_1") == "sample_1")
        #expect(read("https://www.twitch.tv/sample_1/?x=1#y") == "sample_1")
        for text in ["https://m.twitch.tv/", "https://m.twitch.tv/directory", "https://m.twitch.tv/directory/following", "https://www.twitch.tv/login",
                     "https://m.twitch.tv/sample_1/videos", "https://id.twitch.tv/sample_1", "https://example.com/sample_1"] {
            #expect(read(text) == nil)
        }
    }

    @Test func passes() throws {
        let good = Data(#"{"data":{"streamPlaybackAccessToken":{"value":"{\"a\":1}","signature":"abc"}}}"#.utf8)
        let pass = try TwitchRule.pass(status: 200, good)
        #expect(pass == .init(value: #"{"a":1}"#, signature: "abc"))
        #expect(throws: TwitchFailure.offline) { try TwitchRule.pass(status: 200, Data(#"{"data":{"streamPlaybackAccessToken":null}}"#.utf8)) }
        #expect(throws: TwitchFailure.refused("pass 403")) { try TwitchRule.pass(status: 403, Data("no".utf8)) }
        let channel = try #require(TwitchChannel("sample"))
        let address = try #require(TwitchRule.list(channel, .init(value: "a+b&c", signature: "s"), number: 5)).absoluteString
        #expect(address.hasPrefix("https://usher.ttvnw.net/api/v2/channel/hls/sample.m3u8?"))
        #expect(address.hasSuffix("&sig=s&token=a%2Bb%26c"))
    }

    @Test func qualities() throws {
        let list = Data("""
        #EXTM3U
        #EXT-X-MEDIA:TYPE=VIDEO,GROUP-ID="720p60",NAME="720p60"
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720,CODECS="avc1.4D401F,mp4a.40.2",VIDEO="720p60",FRAME-RATE=60.000
        https://example.com/720
        #EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2",VIDEO="audio_only"
        https://example.com/audio
        #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.64002A,mp4a.40.2",VIDEO="chunked",FRAME-RATE=59.940
        https://example.com/source
        #EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=852x480,FRAME-RATE=30.000
        https://example.com/480
        """.utf8)
        let found = try TwitchRule.qualities(status: 200, list)
        #expect(found.map(\.name) == ["1080p60", "720p60", "480p", "Audio only"])
        #expect(found[0].link == "https://example.com/source")
        #expect(TwitchRule.choose("480p", from: found)?.name == "480p")
        #expect(TwitchRule.choose("160p", from: found)?.name == "1080p60")
        #expect(throws: TwitchFailure.offline) { try TwitchRule.qualities(status: 404, Data()) }
        #expect(throws: TwitchFailure.refused("empty list")) { try TwitchRule.qualities(status: 200, Data("#EXTM3U".utf8)) }
    }
}
