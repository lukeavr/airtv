import Foundation

/// A title that was added to the local library by hand, or removed from it. It matches `LocalEntry` in `shared/protocol.ts`.
struct LocalEntry: Codable, Equatable, Sendable {
    var id: TitleID
    /// When it was added or removed, in milliseconds since 1970.
    var changed: Double
    /// Kept after removing a title, so that another device's copy does not bring it back.
    var removed: Bool?
    var name = ""
    var originalName: String?
    var year: Int?
    var genres: [String]?
    var rating: Double?
    var poster: String?
    var backdrop: String?
    var language: String?
    var themes: [String]?

    var isRemoved: Bool { removed == true }

    init(_ title: TitleSummary, changed: Double) {
        (id, self.changed, name, year, genres, rating) = (title.id, changed, title.name, title.year, title.genres, title.rating)
        (poster, backdrop, language, themes) = (title.poster, title.backdrop, title.language, title.themes)
        originalName = title.originalName == title.name ? nil : title.originalName
    }

    init(removed id: TitleID, changed: Double) { (self.id, self.changed, removed) = (id, changed, true) }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(TitleID.self, forKey: .id)
        changed = try fields.decode(Double.self, forKey: .changed)
        removed = try fields.decodeIfPresent(Bool.self, forKey: .removed)
        name = try fields.decodeIfPresent(String.self, forKey: .name) ?? ""
        originalName = try fields.decodeIfPresent(String.self, forKey: .originalName)
        year = try fields.decodeIfPresent(Int.self, forKey: .year)
        genres = try fields.decodeIfPresent([String].self, forKey: .genres)
        rating = try fields.decodeIfPresent(Double.self, forKey: .rating)
        poster = try fields.decodeIfPresent(String.self, forKey: .poster)
        backdrop = try fields.decodeIfPresent(String.self, forKey: .backdrop)
        language = try fields.decodeIfPresent(String.self, forKey: .language)
        themes = try fields.decodeIfPresent([String].self, forKey: .themes)
    }

    /// Descriptions are left out, to keep the list small. A title's page looks its own up.
    var summary: TitleSummary {
        TitleSummary(
            id: id, name: name, originalName: originalName ?? name, year: year, overview: "", genres: genres ?? [], rating: rating,
            poster: poster, backdrop: backdrop, popularity: 0, language: language, themes: themes
        )
    }
}

/// The titles that were added by hand, whether or not they are in TorBox. A TV and the devices linked to it have the same list: for each
/// title, whatever was done last counts. The LG TV has the same rules in local.ts.
struct LocalLibrary: Codable, Equatable, Sendable {
    /// The message between a TV and its devices.
    struct Message: Codable, Sendable { var entries: [LocalEntry] }

    private(set) var entries: [String: LocalEntry] = [:]

    /// Clocks are matched when devices connect, but never to the millisecond. The same action seen twice is closer together than this.
    private static let sameTime = 5000.0
    private static let keepRemovedFor = 365 * 24 * 60 * 60 * 1000.0
    /// One message can hold 1 MB.
    static let messageSize = 400

    init() {}

    var all: [LocalEntry] { entries.values.sorted { $0.id.description < $1.id.description } }
    var titles: [LocalEntry] { entries.values.filter { !$0.isRemoved } }
    func contains(_ id: TitleID) -> Bool { self[id] != nil }
    subscript(id: TitleID) -> LocalEntry? { entries[id.description].flatMap { $0.isRemoved ? nil : $0 } }

    /// Adds a title, or removes it. Returns what other devices have to know.
    mutating func set(_ title: TitleSummary, isIn: Bool, now: Double) -> LocalEntry? {
        guard contains(title.id) != isIn else { return nil }
        // A clock that was put back must not keep the newest action out.
        let time = max(now, (entries[title.id.description]?.changed ?? 0) + 1)
        let entry = isIn ? LocalEntry(title, changed: time) : LocalEntry(removed: title.id, changed: time)
        entries[title.id.description] = entry
        return entry
    }

    /// Takes in what another device knows. Returns whether it was new.
    @discardableResult
    mutating func put(_ new: LocalEntry) -> Bool {
        let key = new.id.description
        guard let old = entries[key] else {
            entries[key] = new
            return true
        }
        if old.isRemoved == new.isRemoved {
            // The themes are looked up a moment after a title was added.
            if !old.isRemoved, old.themes == nil, let themes = new.themes {
                (entries[key]!.themes, entries[key]!.language) = (themes, new.language ?? old.language)
                return true
            }
            guard new.changed > old.changed + Self.sameTime else { return false }
        } else {
            guard new.changed > old.changed else { return false }
        }
        entries[key] = new
        if !new.isRemoved, new.themes == nil { (entries[key]!.themes, entries[key]!.language) = (old.themes, new.language ?? old.language) }
        return true
    }

    /// Fills in what the filters need. Returns the entry when it is still in the list.
    mutating func learn(_ id: TitleID, themes: [String], language: String?) -> LocalEntry? {
        guard var entry = self[id], entry.themes == nil else { return nil }
        (entry.themes, entry.language) = (themes, language ?? entry.language)
        entries[id.description] = entry
        return entry
    }

    mutating func prune(now: Double) { entries = entries.filter { !$0.value.isRemoved || now - $0.value.changed < Self.keepRemovedFor } }

    /// The titles as cards, in name order. One that is in TorBox has its files, so that it plays and shows what was watched.
    func cards(_ catalogue: Catalogue) -> [TitleCard] {
        var known: [TitleID: TitleCard] = [:]
        for card in catalogue.cards {
            // A card with a year of its own holds other seasons, so the title's own card comes first.
            guard !card.isCollection, let id = card.summary?.id, known[id] == nil || card.id == id.description else { continue }
            known[id] = card
        }
        return titles.map { entry in
            var card = known[entry.id] ?? TitleCard(id: entry.id.description, kind: entry.id.kind, name: entry.name, year: entry.year, summary: entry.summary)
            card.saved = Date(timeIntervalSince1970: entry.changed / 1000)
            return card
        }
        .sorted { Library.inOrder($0.name, $1.name) }
    }
}

/// Which titles the Library shows.
enum LibrarySource: String, Codable, CaseIterable, Identifiable, Sendable {
    case local, torBox

    var id: String { rawValue }
    var title: String { self == .local ? "Local library" : "TorBox library" }
}
