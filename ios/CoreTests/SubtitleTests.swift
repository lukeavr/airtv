import Foundation
import Testing
@testable import AirTVCore

@Suite struct SubtitleTests {
    /// Lines with uneven gaps, as people speak.
    private static let film: [Double] = {
        var (time, seed, all) = (40.0, 7, [Double]())
        while time < 5400 {
            all.append(time)
            seed = seed * 16807 % 2_147_483_647
            time += 1.2 + Double(seed % 1000) / 1000 * (seed % 11 == 0 ? 40 : 4)
        }
        return all
    }()

    private static func srt(_ starts: [Double]) -> String {
        let clock = { (time: Double) in
            let ms = Int((time * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return starts.enumerated().map { "\($0.offset + 1)\r\n\(clock($0.element)) --> \(clock($0.element + 1))\r\nWords\r\n" }.joined(separator: "\r\n")
    }

    @Test func textOfAWebSubtitle() {
        let subtitle = WebSubtitle(file: "1951976249", shift: -1.28, speed: 1.0427093)
        #expect(subtitle.text == "web:1951976249:-1280:1.042709")
        #expect(WebSubtitle(subtitle.text)?.text == subtitle.text)
        #expect(WebSubtitle("web:5:0:1") == WebSubtitle(file: "5") && WebSubtitle(WebSubtitle(file: "5").text) == WebSubtitle(file: "5"))
        for odd in ["off", "web:auto", "web:5/../6:0:1", "web:5:0:0", "srt:torrent:1:2", "web:5:x:1", "web::0:1"] { #expect(WebSubtitle(odd) == nil) }
    }

    @Test func findsTheShiftAndTheSpeed() {
        // A quarter of the lines are missing, as in another team's subtitles.
        let other = Self.film.enumerated().filter { $0.offset % 4 != 0 }.map(\.element)
        for speed in [1, 25 / (24000.0 / 1001)] {
            let best = SubtitleRules.align(Self.film, other.map { ($0 - 7.3) / speed })
            #expect(best.score > 0.95 && abs(best.shift - 7.3) < 0.05 && abs(best.speed - speed) < 0.0001)
        }
        let wrong = SubtitleRules.align(Self.film, Self.film.map { $0 * 1.31 + sin($0) * 9 }.sorted())
        #expect(wrong.score < 0.3)
        #expect(SubtitleRules.align([], [1]).score == 0 && SubtitleRules.align([1], []).score == 0)
    }

    @Test func searchAnswer() throws {
        let reply = Data(#"""
        {"subtitles":[{"lang":"fre","url":"https://x/file/1"},{"lang":"eng","url":"https://x/file/2","movieReleaseName":"Film.2020.HDTV.x264-ABC"},
         {"lang":"eng","url":"https://x/file/3","movieReleaseName":"","subtitleFileName":"Film.2020.1080p.BluRay.x264-SAMPLE.srt"},
         {"lang":"eng","url":"https://x/file/3"},{"lang":"eng","url":"https://x/file/../4x"},{"lang":"eng"}]}
        """#.utf8)
        let found = try #require(SubtitleRules.candidates(reply, fileName: "Film.2020.2160p.BluRay.x265-SAMPLE.mkv"))
        #expect(found.map(\.file) == ["3", "2"] && found[0].release.hasSuffix("SAMPLE.srt"))
        #expect(SubtitleRules.candidates(Data("no".utf8), fileName: "") == nil)
        #expect(SubtitleRules.path(imdb: "tt1", kind: .show, season: 2, episode: 3) == "subtitles/series/tt1:2:3.json")
        #expect(SubtitleRules.path(imdb: "tt1", kind: .movie, season: nil, episode: nil) == "subtitles/movie/tt1.json")
        #expect(SubtitleRules.path(imdb: "tt1", kind: .show, season: nil, episode: nil) == nil)
    }

    @Test func subtitlesForTheTVComeFirst() {
        let candidate = { (file: String) in SubtitleRules.Candidate(file: file, release: "R\(file)") }
        let styled = "[Events]\nDialogue: 0,0:00:01.00"
        let late = Self.srt(Self.film.map { $0 + 4000 })
        let files = [(candidate("1"), styled), (candidate("2"), late), (candidate("3"), Self.srt(Self.film.map { $0 - 2 })), (candidate("4"), "1\n00:00:01,000 --> 00:00:02,000\nAd")]
        let plain = SubtitleRules.choose(files, reference: [], duration: 5500)
        #expect(plain.map(\.subtitle.file) == ["3", "2"] && plain.allSatisfy { $0.worksOnTV && !$0.isSynced })
        let synced = SubtitleRules.choose(files, reference: [Self.film], duration: 5500)
        #expect(synced.map(\.subtitle.file) == ["3"] && synced[0].isSynced && abs(synced[0].subtitle.shift - 2) < 0.05)
        // Only when nothing else is left.
        let last = SubtitleRules.choose([files[0], files[3]], reference: [Self.film], duration: 5500)
        #expect(last.map(\.subtitle.file) == ["1"] && !last[0].worksOnTV && last[0].name == "English, not on the TV, R1")
    }

    // MARK: The index of an MKV

    private static func bytes(_ value: Int) -> [UInt8] {
        var (rest, all) = (value, [UInt8]())
        repeat {
            all.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        } while rest > 0
        return all
    }

    private static func element(_ id: Int, _ content: [UInt8]) -> [UInt8] {
        bytes(id) + [0x10 | UInt8(content.count >> 24), UInt8(content.count >> 16 & 0xFF), UInt8(content.count >> 8 & 0xFF), UInt8(content.count & 0xFF)] + content
    }

    private static func video(times: [Double]) -> Data {
        let track = { (number: Int, type: Int, language: String) in
            element(0xAE, element(0xD7, bytes(number)) + element(0x83, bytes(type)) + element(0x22B59C, Array(language.utf8)))
        }
        let tracks = element(0x1654AE6B, track(1, 1, "und") + track(2, 0x11, "fre") + track(3, 0x11, "eng"))
        let info = element(0x1549A966, element(0x2AD7B1, bytes(1_000_000)))
        let cues = element(0x1C53BB6B, times.flatMap { time in
            element(0xBB, element(0xB3, bytes(Int(time * 1000))) + element(0xB7, element(0xF7, [1])) + element(0xB7, element(0xF7, [3])))
        })
        let seek = { (position: Int) in
            element(0x114D9B74, element(0x4DBB, element(0x53AB, bytes(0x1C53BB6B)) + element(0x53AC, [UInt8(position >> 24), UInt8(position >> 16 & 0xFF), UInt8(position >> 8 & 0xFF), UInt8(position & 0xFF)])))
        }
        let cluster = element(0x1F43B675, [UInt8](repeating: 0, count: 400_000))
        let before = seek(0).count + info.count + tracks.count + cluster.count
        return Data(element(0x1A45DFA3, [0]) + element(0x18538067, seek(before) + info + tracks + cluster + cues))
    }

    @Test func timesFromTheIndex() async throws {
        let video = Self.video(times: Self.film)
        var asked = 0
        let times = try await SubtitleIndex.times { from, length in
            asked += min(length, video.count - from)
            return video.subdata(in: from..<min(video.count, from + length))
        }
        #expect(times.count == 1 && times.first?.count == Self.film.count)
        #expect(zip(times.first ?? [], Self.film).allSatisfy { abs($0 - $1) < 0.0011 })
        #expect(asked < video.count)
        // Anything else has no times, and neither has a file that was cut off anywhere.
        #expect(try await SubtitleIndex.times { _, _ in Data("not a video".utf8) }.isEmpty)
        for length in [0, 1, 5, 20, 40, 60, 90, 130] {
            #expect(try await SubtitleIndex.times { from, _ in video.prefix(length).dropFirst(from) }.isEmpty)
        }
    }
}
