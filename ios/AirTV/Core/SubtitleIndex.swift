import Foundation

/// Reads when a video's own subtitles appear from the index of an MKV, without reading the video.
/// The TV has the same rules in `mkv.ts`.
enum SubtitleIndex {
    static let head = 256 * 1024
    private static let largestIndex = 16 * 1024 * 1024
    /// Tracks with fewer lines hold only signs or forced lines.
    private static let fewestLines = 20
    private static let mostTracks = 3

    private enum ID {
        static let ebml = 0x1A45DFA3, segment = 0x18538067, seekHead = 0x114D9B74, seek = 0x4DBB, seekID = 0x53AB, seekPosition = 0x53AC
        static let info = 0x1549A966, scale = 0x2AD7B1, cluster = 0x1F43B675
        static let tracks = 0x1654AE6B, track = 0xAE, number = 0xD7, type = 0x83, language = 0x22B59C, languageTag = 0x22B59D
        static let cues = 0x1C53BB6B, cue = 0xBB, time = 0xB3, places = 0xB7, cueTrack = 0xF7
        static let subtitle = 0x11
    }

    private struct Element {
        var id: Int
        var start: Int
        var end: Int
    }

    /// The start times of each subtitle track, in seconds. English tracks come first, then those with the most lines.
    /// `read` gets a part of the file: where it starts, and its length.
    static func times(read: (Int, Int) async throws -> Data) async throws -> [[Double]] {
        let head = [UInt8](try await read(0, head))
        guard let first = element(head, 0), first.id == ID.ebml, let segment = element(head, first.end), segment.id == ID.segment else { return [] }
        var scale = 1_000_000
        var index: Int?
        var tracks: [Int: (isEnglish: Bool, times: [Double])] = [:]
        for part in inside(head, segment.start, head.count) {
            if part.id == ID.cluster { break }
            switch part.id {
            case ID.seekHead:
                for seek in inside(head, part.start, part.end) where seek.id == ID.seek {
                    let values = inside(head, seek.start, seek.end)
                    guard let id = values.first(where: { $0.id == ID.seekID }), whole(head, id) == ID.cues,
                          let position = values.first(where: { $0.id == ID.seekPosition }).flatMap({ whole(head, $0) }) else { continue }
                    let (place, overflow) = segment.start.addingReportingOverflow(position)
                    if !overflow { index = place }
                }
            case ID.info:
                if let found = inside(head, part.start, part.end).first(where: { $0.id == ID.scale }).flatMap({ whole(head, $0) }) { scale = found }
            case ID.tracks:
                for track in inside(head, part.start, part.end) where track.id == ID.track {
                    let values = inside(head, track.start, track.end)
                    let value = { (wanted: Int) in values.first { $0.id == wanted } }
                    guard let number = value(ID.number).flatMap({ whole(head, $0) }),
                          value(ID.type).flatMap({ whole(head, $0) }) == ID.subtitle else { continue }
                    // English is what a track without a language has.
                    let language = (value(ID.languageTag) ?? value(ID.language)).map {
                        String(decoding: head[$0.start..<min($0.end, head.count)], as: UTF8.self)
                    }
                    tracks[number] = ((language ?? "eng").lowercased().hasPrefix("en"), [])
                }
            default: break
            }
        }
        guard let index, !tracks.isEmpty else { return [] }
        let start = [UInt8](try await read(index, 16))
        guard let cues = element(start, 0), cues.id == ID.cues, cues.end - cues.start <= largestIndex else { return [] }
        let data = [UInt8](try await read(index + cues.start, cues.end - cues.start))
        for cue in inside(data, 0, data.count) where cue.id == ID.cue {
            let values = inside(data, cue.start, cue.end)
            guard let time = values.first(where: { $0.id == ID.time }).flatMap({ whole(data, $0) }) else { continue }
            for place in values where place.id == ID.places {
                guard let track = inside(data, place.start, place.end).first(where: { $0.id == ID.cueTrack }).flatMap({ whole(data, $0) }) else { continue }
                tracks[track]?.times.append(Double(time) * Double(scale) / 1e9)
            }
        }
        return tracks.sorted { $0.key < $1.key }.map(\.value).filter { $0.times.count >= fewestLines }
            .sorted { $0.isEnglish != $1.isEnglish ? $0.isEnglish : $0.times.count > $1.times.count }
            .prefix(mostTracks).map { $0.times.sorted() }
    }

    /// One element's name and where its content is. Nil when it is not whole.
    private static func element(_ data: [UInt8], _ at: Int) -> Element? {
        func number(_ from: Int, keepsMarker: Bool) -> (value: Int, length: Int)? {
            guard data.indices.contains(from), data[from] != 0 else { return nil }
            let length = data[from].leadingZeroBitCount + 1
            guard from + length <= data.count else { return nil }
            var value = keepsMarker ? Int(data[from]) : Int(data[from]) & (0xFF >> length)
            for i in 1..<max(1, length) { value = value << 8 | Int(data[from + i]) }
            return (value, length)
        }
        guard let id = number(at, keepsMarker: true), id.length <= 4, let size = number(at + id.length, keepsMarker: false) else { return nil }
        let start = at + id.length + size.length
        // A size of all ones means that it is not known. It then ends after everything that was read.
        return Element(id: id.value, start: start, end: start + size.value)
    }

    /// The elements inside a part of the data. The last one can end after it.
    private static func inside(_ data: [UInt8], _ start: Int, _ end: Int) -> [Element] {
        var all: [Element] = []
        var at = start
        while at < min(end, data.count), let next = element(data, at) {
            all.append(next)
            at = next.end
        }
        return all
    }

    /// A whole number of up to 7 bytes, or nil when it is longer or was not read in full.
    private static func whole(_ data: [UInt8], _ element: Element) -> Int? {
        guard element.end <= data.count, element.end - element.start <= 8 else { return nil }
        var value = 0
        for byte in data[element.start..<element.end] {
            guard value < 1 << 55 else { return nil }
            value = value << 8 | Int(byte)
        }
        return value
    }
}
