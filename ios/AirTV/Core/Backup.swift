import Foundation

/// Everything that can be carried to another iPad or iPhone, as a text file that can be read and edited by hand.
///
/// It holds the owner's keys as they are, so it is only made when the owner asks for it, and it is never logged. Nothing in it belongs to one
/// device: links to TVs and the sign-in to Trakt are left out, because each device needs its own.
///
/// `Source` is where a video from an addon came from (`StremioStore.Source`), which is written as it is.
struct Backup<Source: Codable> {
    struct Keys: Codable, Equatable {
        var torBox: String?
        var theMovieDatabase: String?
        var traktClientID: String?
        var twitchClientID: String?
    }

    struct Addon: Codable, Equatable {
        /// Only there to recognise it by. The addon's own name is asked for again.
        var name: String?
        var address: String
    }

    struct Choices: Codable, Equatable {
        var audioLanguage: String?
        /// Empty for no subtitles.
        var subtitleLanguage: String?
        var mobileData: String?
        var showHiddenFiles: Bool?
        var sort: String?
        var library: String?
        var wakeShortcut: String?
        var controlBetweenDevices: Bool?
        var youTube: Bool?
        var twitch: Bool?
        var streamFilter: StreamFilter?
    }

    struct Look: Codable, Equatable {
        var accent: String?
        var matchBackground: Bool?
        var iconFollowsWallpaper: Bool?
        var frosting: String?
        var titleArt: Bool?
        var usesWallpaper: Bool?
    }

    struct Trakt: Codable, Equatable {
        var account: String
        /// What Trakt has been told, so that a play that was deleted there is not added again.
        var told: [String: Double]
    }

    var keys: Keys?
    var addons: [Addon]?
    var settings: Choices?
    var appearance: Look?
    var localLibrary: [LocalEntry]?
    var watching: [PositionRecord]?
    var upNext: UpNextList?
    var trakt: Trakt?
    var sources: [String: Source]?
    /// The tracks chosen by hand in each folder.
    var tracks: [String: FolderTracks]?
    /// Which titles the files in TorBox are, with what The Movie Database says about them.
    var titles: Matches?
    /// The wallpaper, a JPEG.
    var picture: Data?

    init() {}
}

/// Why a file cannot be imported. The words of the file are never in it.
enum BackupProblem: LocalizedError, Equatable {
    case notAirTV, newer
    /// The text is not JSON any more, from about this line.
    case broken(line: Int?)
    /// Something in this section is not what it should be.
    case section(String)

    var errorDescription: String? {
        switch self {
        case .notAirTV: "This is not a file with AirTV settings."
        case .newer: "This file was made by a newer version of AirTV. Update AirTV on this device first."
        case .broken(let line):
            "This file can\u{2019}t be read\(line.map { ". The problem is near line \($0)" } ?? ""). If you edited it, check for a missing comma, quotation mark or bracket."
        case .section(let name): "The part \u{201C}\(name)\u{201D} of this file can\u{2019}t be read. If you edited it, compare it with a new export."
        }
    }
}

// MARK: The file

/// The parts of the file, in the order in which they are written: what is edited by hand comes first, and what is long comes last.
private enum Section: String, CodingKey, CaseIterable {
    case airTV, keys, addons, settings, appearance, trakt, localLibrary, continueWatching, upNext, addonVideos, trackChoices, matchedTitles, wallpaper
}

private struct Heading: Codable {
    static let newest = 1
    static let about = "This file holds your keys. Anyone who has it can use your accounts, so keep it private. You can change the text between the quotation marks, "
        + "or leave out a whole part. An empty key leaves the one on the device as it is."

    var version: Int
    var about: String?
    var exported: String?
}

extension Backup {
    /// The file. Each part is written by itself, because an encoder cannot keep them in this order.
    func text(at time: Date = .now) throws -> Data {
        let encoder = JSONEncoder()
        var parts: [String] = []
        func add(_ section: Section, _ value: (some Encodable)?, isLong: Bool = false) throws {
            guard let value else { return }
            encoder.outputFormatting = isLong ? [.sortedKeys, .withoutEscapingSlashes] : [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            // A line break inside a text is written as \n, so every line here can be indented.
            let lines = String(decoding: try encoder.encode(value), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
            parts.append("  \"\(section.rawValue)\" : " + lines.joined(separator: "\n  "))
        }
        try add(.airTV, Heading(version: Heading.newest, about: Heading.about, exported: time.formatted(.iso8601)))
        try add(.keys, keys)
        try add(.addons, addons)
        try add(.settings, settings)
        try add(.appearance, appearance)
        try add(.trakt, trakt)
        try add(.localLibrary, localLibrary)
        try add(.continueWatching, watching)
        try add(.upNext, upNext)
        try add(.addonVideos, sources)
        try add(.trackChoices, tracks)
        try add(.matchedTitles, titles, isLong: true)
        try add(.wallpaper, picture, isLong: true)
        return Data("{\n\(parts.joined(separator: ",\n"))\n}\n".utf8)
    }

    /// Reads a file, which may have been edited by hand. A comma too many is accepted, and so are parts that are not there.
    init(file: Data) throws {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        // Windows can put a mark before the text.
        let mark = Data([0xEF, 0xBB, 0xBF])
        do {
            self = try decoder.decode(Reader<Source>.self, from: file.starts(with: mark) ? file.dropFirst(mark.count) : file).backup
        } catch let problem as BackupProblem {
            throw problem
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            guard let text = String(data: file, encoding: .utf8), text.contains("\"\(Section.airTV.rawValue)\"") else { throw BackupProblem.notAirTV }
            var check = SyntaxCheck(text)
            throw BackupProblem.broken(line: check.firstProblem())
        } catch {
            throw BackupProblem.notAirTV
        }
        tidy()
    }

    /// Leaves out what cannot be used.
    private mutating func tidy() {
        func clean(_ text: String?) -> String? { text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
        keys = keys.map { Keys(torBox: clean($0.torBox), theMovieDatabase: clean($0.theMovieDatabase), traktClientID: clean($0.traktClientID), twitchClientID: clean($0.twitchClientID)) }
        addons = addons?.filter { clean($0.address) != nil }
        localLibrary = localLibrary?.filter { !$0.isRemoved && !$0.name.isEmpty }
        watching = watching?.filter { FileID($0.file) != nil }
        sources = sources?.filter { FileID($0.key) != nil }
    }
}

/// Finds the line where a file that was edited stops being JSON. The decoder only knows that it does, and what it says differs between systems.
struct SyntaxCheck {
    private struct Stop: Error {}

    private let bytes: [UInt8]
    private var place = 0
    /// Where the piece that is being read begins.
    private var start = 0

    init(_ text: String) { bytes = Array(text.utf8) }

    /// From 1. Nil when nothing is wrong.
    mutating func firstProblem() -> Int? {
        do {
            try value(depth: 0)
            guard next() == nil else { throw Stop() }
            return nil
        } catch {
            return bytes[..<min(start, bytes.count)].count { $0 == UInt8(ascii: "\n") } + 1
        }
    }

    /// The next byte that is not a space or a line break.
    private mutating func next() -> UInt8? {
        while place < bytes.count, bytes[place] <= 32 || (place < 3 && bytes[place] >= 0xBB) { place += 1 }
        start = place
        return place < bytes.count ? bytes[place] : nil
    }

    private mutating func take(_ wanted: Character) throws {
        guard next() == wanted.asciiValue else { throw Stop() }
        place += 1
    }

    private mutating func value(depth: Int) throws {
        guard depth < 100 else { throw Stop() }
        switch next() {
        case UInt8(ascii: "{"): try list(until: "}") { check in
            try check.string()
            try check.take(":")
            try check.value(depth: depth + 1)
        }
        case UInt8(ascii: "["): try list(until: "]") { try $0.value(depth: depth + 1) }
        case UInt8(ascii: "\""): try string()
        default:
            // A number, true, false or null.
            while place < bytes.count, !" \r\n\t,]}".utf8.contains(bytes[place]) { place += 1 }
            let word = String(decoding: bytes[start..<place], as: UTF8.self)
            guard ["true", "false", "null"].contains(word) || Double(word) != nil else { throw Stop() }
        }
    }

    private mutating func list(until end: Character, _ item: (inout Self) throws -> Void) throws {
        place += 1
        while next() != end.asciiValue {
            try item(&self)
            if next() == UInt8(ascii: ",") { place += 1 } else if bytes[safe: place] != end.asciiValue { throw Stop() }
        }
        place += 1
    }

    private mutating func string() throws {
        try take("\"")
        while place < bytes.count, bytes[place] != UInt8(ascii: "\"") {
            // The closing quotation mark is missing.
            guard bytes[place] != UInt8(ascii: "\n") else { throw Stop() }
            place += bytes[place] == UInt8(ascii: "\\") ? 2 : 1
        }
        guard place < bytes.count else { throw Stop() }
        place += 1
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Reads each part by itself, to say which one is wrong.
private struct Reader<Source: Codable>: Decodable {
    var backup = Backup<Source>()

    init(from decoder: Decoder) throws {
        let parts = try decoder.container(keyedBy: Section.self)
        guard parts.contains(.airTV) else { throw BackupProblem.notAirTV }
        func read<Value: Decodable>(_ section: Section) throws -> Value? {
            do { return try parts.decodeIfPresent(Value.self, forKey: section) } catch { throw BackupProblem.section(section.rawValue) }
        }
        guard let heading: Heading = try read(.airTV) else { throw BackupProblem.notAirTV }
        guard heading.version <= Heading.newest else { throw BackupProblem.newer }
        backup.keys = try read(.keys)
        backup.addons = try read(.addons)
        backup.settings = try read(.settings)
        backup.appearance = try read(.appearance)
        backup.trakt = try read(.trakt)
        backup.localLibrary = try read(.localLibrary)
        backup.watching = try read(.continueWatching)
        backup.upNext = try read(.upNext)
        backup.sources = try read(.addonVideos)
        backup.tracks = try read(.trackChoices)
        backup.titles = try read(.matchedTitles)
        backup.picture = try read(.wallpaper)
    }
}

// MARK: Importing

/// What can be chosen when importing.
enum BackupPart: String, CaseIterable, Identifiable, Sendable {
    case keys, addons, localLibrary, watching, titles, settings, appearance

    var id: String { rawValue }
    var title: String {
        switch self {
        case .keys: "Keys"
        case .addons: "Stremio addons"
        case .localLibrary: "Local library"
        case .watching: "Continue Watching and history"
        case .titles: "Matched titles"
        case .settings: "Settings"
        case .appearance: "Appearance"
        }
    }
}

struct BackupContent: Identifiable, Equatable, Sendable {
    var part: BackupPart
    var detail: String
    var id: BackupPart { part }
}

extension Backup {
    /// The parts that the file has something for, each with a few words about it.
    var parts: [BackupContent] {
        BackupPart.allCases.compactMap { part in detail(part).map { BackupContent(part: part, detail: $0) } }
    }

    private func detail(_ part: BackupPart) -> String? {
        func count(_ number: Int?, _ one: String, _ more: String) -> String? {
            number.flatMap { $0 == 0 ? nil : $0 == 1 ? "1 \(one)" : "\($0) \(more)" }
        }
        switch part {
        case .keys:
            let names = [keys?.torBox == nil ? nil : "TorBox", keys?.theMovieDatabase == nil ? nil : "The Movie Database", keys?.traktClientID == nil ? nil : "Trakt", keys?.twitchClientID == nil ? nil : "Twitch"]
            return names.contains { $0 != nil } ? names.compactMap(\.self).joined(separator: ", ") : nil
        case .addons: return count(addons?.count, "addon", "addons")
        case .localLibrary: return count(localLibrary?.count, "title", "titles")
        case .watching: return count(watching?.count, "video", "videos") ?? (upNext?.episodes?.isEmpty == false ? "Up Next" : nil)
        case .titles: return count(titles?.titles.count, "title", "titles")
        case .settings: return settings == nil ? nil : "Languages, library and more"
        case .appearance: return appearance == nil ? nil : picture == nil ? "Accent colour" : "Accent colour and wallpaper"
        }
    }
}

extension LocalLibrary {
    /// Adds the titles of a file. A title that was removed here after the file was made is added as new, because it was asked for. The others keep
    /// the day they were added. Nothing is removed. Returns what other devices have to know.
    mutating func restore(_ given: [LocalEntry], now: Double) -> [LocalEntry] {
        given.compactMap { entry in
            guard !entry.isRemoved, !contains(entry.id) else { return nil }
            var entry = entry
            entry.changed = entries[entry.id.description].map { max(now, $0.changed + 1) } ?? min(entry.changed, now)
            return put(entry) ? entry : nil
        }
    }
}

extension Matches {
    /// Adds the matches of a file. What was chosen by hand here stays, and so does what was found here, unless the file has a choice made by hand.
    mutating func restore(_ given: Matches) {
        titles.merge(given.titles) { here, _ in here }
        for (key, entry) in given.entries where entry.title != nil || entry.isChosen {
            let here = entries[key]
            guard here?.isChosen != true, entry.isChosen || here?.title == nil else { continue }
            entries[key] = entry
        }
        if let given = given.listed { listed = (listed ?? [:]).merging(given) { here, _ in here } }
    }
}

extension TraktState {
    /// Takes in what Trakt was told by another device with the same account.
    mutating func restore(_ given: [String: Double]) { told.merge(given) { max($0, $1) } }
}
