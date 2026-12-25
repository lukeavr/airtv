import Foundation

/// The library as the TV gets it. It matches `Title` and `LibraryPart` in `shared/protocol.ts`.
struct LibraryForTV: Sendable {
    struct Part: Codable, Sendable {
        var version: String
        var part: Int
        var parts: Int
        var movieKey: String
        var titles: [Title]
    }

    struct Title: Codable, Sendable {
        var id: String
        var kind: String
        var name: String
        var year: Int?
        var genres: [String]?
        var overview: String?
        var rating: Double?
        var poster: String?
        var backdrop: String?
        var language: String?
        var themes: [String]?
        /// Milliseconds since 1970.
        var added: Double
        var files: [File]
    }

    struct File: Codable, Sendable {
        var file: String
        var title: String
        var name: String
        var detail: String
        var folder: String
        var season: Int?
        var episodes: [Int]?
        var srt: [Subtitle]?
    }

    struct Subtitle: Codable, Sendable {
        var file: String
        var title: String
    }

    /// The TV accepts up to 1 MB in one message.
    private static let partSize = 400_000

    let version: String
    let parts: [Part]

    init(_ catalogue: Catalogue, _ library: Library, movieKey: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var groups: [[Title]] = [[]]
        var size = 0
        // A simple checksum (FNV-1a) is enough to notice a change.
        var sum: UInt64 = 0xcbf2_9ce4_8422_2325
        func count(_ data: Data) { for byte in data { sum = (sum ^ UInt64(byte)) &* 0x100_0000_01b3 } }
        count(Data(movieKey.utf8))
        for card in catalogue.cards {
            let title = Self.title(card, catalogue, library)
            guard let data = try? encoder.encode(title) else { continue }
            count(data)
            if size + data.count > Self.partSize, size > 0 {
                groups.append([])
                size = 0
            }
            groups[groups.count - 1].append(title)
            size += data.count
        }
        let version = String(sum, radix: 16)
        self.version = version
        parts = groups.enumerated().map { Part(version: version, part: $0, parts: groups.count, movieKey: movieKey, titles: $1) }
    }

    private static func title(_ card: TitleCard, _ catalogue: Catalogue, _ library: Library) -> Title {
        let summary = card.summary
        return Title(
            id: card.id, kind: card.isCollection ? "folder" : card.kind.rawValue, name: card.name, year: card.year, genres: summary?.genres,
            overview: summary?.overview, rating: summary?.rating, poster: summary?.poster, backdrop: summary?.backdrop,
            language: summary?.language, themes: summary?.themes,
            added: (card.added.timeIntervalSince1970 * 1000).rounded(),
            files: card.entries.sorted { $0.video.size > $1.video.size }.map { entry in
                let video = entry.video
                let subtitles = library.subtitles(for: video).map { Subtitle(file: $0.id.description, title: $0.name) }
                return File(
                    file: video.id.description, title: catalogue.name(of: video), name: video.fileName, detail: video.detail, folder: video.folder,
                    season: entry.season, episodes: entry.season == nil ? nil : entry.episodes, srt: subtitles.isEmpty ? nil : subtitles
                )
            }
        )
    }
}

extension Video {
    /// Such as "4K, HDR, 24 GB".
    var detail: String {
        [Title.quality(of: "\(fileName) \(path.first ?? "")"), size.formatted(.byteCount(style: .file))].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
