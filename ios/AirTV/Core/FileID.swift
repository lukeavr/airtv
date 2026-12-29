import Foundation

/// A file's permanent ID, such as `torrent:123:4`. The TV uses the same text.
/// A title that plays through an addon's own link has one too, such as `link:1206:0`. It says which title it is.
struct FileID: Hashable, Codable, CustomStringConvertible, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case torrent, usenet, webdl, link

        /// The ones that TorBox has a list of.
        static let torBox: [Kind] = [.torrent, .usenet, .webdl]

        /// The part of TorBox's addresses for this kind.
        var path: String { self == .torrent ? "torrents" : rawValue }
        var idName: String { self == .webdl ? "web_id" : "\(rawValue)_id" }
        var title: String {
            switch self {
            case .torrent: "Torrents"
            case .usenet: "Usenet"
            case .webdl: "Web downloads"
            case .link: "Addon links"
            }
        }
    }

    var kind: Kind
    var download: Int
    var file: Int

    var description: String { "\(kind.rawValue):\(download):\(file)" }

    init(kind: Kind, download: Int, file: Int) {
        (self.kind, self.download, self.file) = (kind, download, file)
    }

    init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 3, let kind = Kind(rawValue: String(parts[0])),
              let download = Int(parts[1]), let file = Int(parts[2]) else { return nil }
        self.init(kind: kind, download: download, file: file)
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let id = FileID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a file ID"))
        }
        self = id
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Titles that play through an addon's own link: `link:<number × 2, plus 1 for a show>:<season × 100000 + episode>`.
/// Another stream of the same title has the same ID, so it carries on from the same place. `shared/streams.ts` has the same rule.
extension FileID {
    private static let episodes = 100_000

    init(linked title: TitleID, _ place: TitleCard.Place?) {
        let isShow = title.kind == .show
        self.init(
            kind: .link, download: title.number * 2 + (isShow ? 1 : 0),
            file: isShow ? (place?.season ?? 0) * Self.episodes + (place?.episode ?? 0) : 0
        )
    }

    /// The title that the ID says. Nil for a file in TorBox.
    var linkedTitle: TitleID? { kind == .link ? TitleID(download % 2 == 1 ? .show : .movie, download / 2) : nil }

    var linkedPlace: TitleCard.Place? {
        kind == .link && download % 2 == 1 ? .init(season: file / Self.episodes, episode: file % Self.episodes) : nil
    }
}
