import Foundation

/// What a file seems to be, from its name and the folders it is in. This is what is looked up in The Movie Database.
struct Guess: Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case movie, show }

    var kind: Kind
    var name: String
    var year: Int?
    /// The year is when the video was made or shown, so it keeps videos apart but says nothing about the release.
    var isDated = false
    /// Only for shows. Season 0 holds specials.
    var season: Int?
    /// More than one when a file holds several episodes.
    var episodes: [Int] = []
    /// What the file name says after the episode's number.
    var rest = ""
    /// Only the very same name counts, because the name is no more than a hint.
    var isStrict = false

    /// The same for every file that belongs to the same movie or show, so that each is looked up once.
    var key: String { "\(base):\(year.map(String.init) ?? "")" }
    var base: String { "\(kind.rawValue):\(Self.plain(name))" }

    /// For comparing with The Movie Database.
    var releaseYear: Int? { isDated ? nil : year }

    /// The series that a video named like "Story 1 Introduction" could belong to.
    var series: Guess? {
        guard kind == .movie, let found = Title.series(name) else { return nil }
        var guess = Guess(.show, found.name, year)
        (guess.isDated, guess.season, guess.episodes) = (isDated, 1, [found.number])
        return guess
    }

    /// The movie that an episode could be, by the name after its number. A show with a single file can be a movie by its own name.
    func movie(isAlone: Bool) -> Guess? {
        guard kind == .show else { return nil }
        let own = Title.split(rest)
        var guess = Guess(.movie, own.name, own.year ?? (isDated ? year : nil))
        if guess.year != nil || Self.plain(own.name).split(separator: " ").count > 1, !own.name.isEmpty {
            guess.isStrict = true
            return guess
        }
        guard isAlone else { return nil }
        guess = Guess(.movie, name, year)
        guess.isDated = isDated
        return guess
    }

    /// `path` holds the download's name and the folders inside it. `companions` is how many videos the folder has.
    /// Returns nil for extras, such as trailers.
    init?(file: String, path: [String], companions: Int) {
        let stem = (file as NSString).deletingPathExtension
        let folders = path.reversed()
        guard !Self.isExtra(stem), !path.dropFirst().contains(where: Self.isExtra) else { return nil }
        let (text, date) = Title.undated(Title.spaced(stem))
        let folderSeason = folders.lazy.compactMap(Self.season).first

        if let found = Title.episode(in: text) {
            self.init(show: found.show, folders: Array(folders), season: found.season, episodes: found.episodes)
            rest = found.rest
            if year == nil, date == nil, let shown = Title.yearAfterEpisode(found.rest) { (year, isDated) = (shown, true) }
        } else if let folderSeason, let number = Self.looseEpisode(text) {
            self.init(show: "", folders: Array(folders), season: folderSeason, episodes: [number])
        } else if companions > 1, let found = Self.numbered(text) {
            self.init(show: found.show, folders: Array(folders), season: folderSeason ?? 1, episodes: [found.episode])
        } else {
            let own = Title.split(text)
            // A short name such as "movie.mkv" says less than the folder it is in.
            let around = companions == 1 && own.year == nil && date == nil ? folders.lazy.map { Title.split(Title.spaced($0)) }.first { $0.year != nil } : nil
            let best = around ?? own
            guard !best.name.isEmpty else { return nil }
            self.init(.movie, best.name, best.year)
        }
        if year == nil, let date { (year, isDated) = (date, true) }
    }

    private init(_ kind: Kind, _ name: String, _ year: Int?) { (self.kind, self.name, self.year) = (kind, Title.undivided(name), year) }

    private init?(show: String, folders: [String], season: Int, episodes: [Int]) {
        var named = Title.split(show)
        if named.name.isEmpty {
            // The nearest folder that is more than "Season 2".
            named = folders.lazy.map(Self.showName).first { !$0.name.isEmpty } ?? named
        }
        guard !named.name.isEmpty else { return nil }
        self.init(.show, named.name, named.year)
        (self.season, self.episodes) = (season, episodes)
    }

    /// Letters and numbers only, so that small differences in spelling do not matter.
    static func plain(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        return folded.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    // MARK: Reading names

    private static let seasonWord = Title.pattern(#"(?i)\b(?:season|series|staffel|saison) ?(\d{1,2})\b|\bS(\d{1,2})\b(?! ?E\d)"#)
    private static let specials = Title.pattern(#"(?i)^specials?$"#)
    private static let loose = Title.pattern(#"(?i)^(?:e|ep|episode)? ?(\d{1,3})\b|\b(?:e|ep|episode) ?(\d{1,3})\b"#)
    private static let dashed = Title.pattern(#"^(.*\p{L}.*?) - (\d{2,4})(?:v\d)?(?= |$|\[|\()"#)
    private static let episodeNumber = Title.pattern(#"(?i)\b(?:e|ep|episode) ?(\d{1,3})\b"#)
    private static let extra = Title.pattern(#"(?i)^(?:extras?|featurettes?|trailers?|bonus|behind the scenes|deleted scenes|interviews|samples?|nc(?:op|ed) ?\d*)$|\b(?:trailer|featurette)$"#)

    private static func isExtra(_ name: String) -> Bool {
        let text = Title.spaced(name).trimmingCharacters(in: .whitespaces)
        return Title.first(extra, in: text as NSString) != nil
    }

    static func season(_ folder: String) -> Int? {
        let text = Title.spaced(folder) as NSString
        if Title.first(specials, in: text) != nil { return 0 }
        return Title.first(seasonWord, in: text).flatMap { Title.number(1, $0, text) ?? Title.number(2, $0, text) }
    }

    /// The number in names such as "Season 2 Episode 3". Only used for files linked by hand, because the words can also be part of a name.
    static func episodeWord(_ text: String) -> Int? {
        let text = text as NSString
        return Title.first(episodeNumber, in: text).flatMap { Title.number(1, $0, text) }
    }

    private static func showName(_ folder: String) -> (name: String, year: Int?) {
        let text = Title.spaced(folder) as NSString
        if Title.first(specials, in: text) != nil { return ("", nil) }
        let end = Title.first(seasonWord, in: text)?.range.location ?? text.length
        return Title.split(text.substring(to: end))
    }

    private static func looseEpisode(_ text: String) -> Int? {
        let text = text as NSString
        return Title.first(loose, in: text).flatMap { Title.number(1, $0, text) ?? Title.number(2, $0, text) }
    }

    /// Names such as "Sea Life - 05". A year there is not an episode.
    private static func numbered(_ text: String) -> (show: String, episode: Int)? {
        let text = text as NSString
        guard let match = Title.first(dashed, in: text), let number = Title.number(2, match, text), !(1900...2100).contains(number) else { return nil }
        return (text.substring(with: match.range(at: 1)), number)
    }
}
