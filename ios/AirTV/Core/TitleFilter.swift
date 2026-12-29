import Foundation

/// Which titles of the library to show. The TV has the same choices in filters.ts.
struct TitleFilter: Equatable, Sendable {
    enum State: String, CaseIterable, Sendable {
        case unwatched, started, watched

        var name: String { rawValue.capitalized }
    }

    var kind: Guess.Kind?
    var genre: String?
    var decade: Int?
    var theme: String?
    var rating: Int?
    var language: String?
    var state: State?
    /// Only what was not found in The Movie Database.
    var lacksDetails = false

    /// The kind is chosen on its own, so it does not count.
    var count: Int {
        [genre != nil, decade != nil, theme != nil, rating != nil, language != nil, state != nil, lacksDetails].count(where: { $0 })
    }

    /// `isDone` also knows about shows that are not in TorBox, for which the lists of The Movie Database are needed.
    func shows(_ card: TitleCard, _ positions: Positions, isDone: ((TitleCard) -> Bool)? = nil) -> Bool {
        let summary = card.summary
        if let kind, card.kind != kind || card.isCollection { return false }
        if lacksDetails, summary != nil { return false }
        if let genre, summary?.genres.contains(genre) != true { return false }
        if let decade, card.year.map({ $0 / 10 * 10 }) != decade { return false }
        if let theme, summary?.themes?.contains(theme) != true { return false }
        if let rating, (summary?.rating ?? 0) < Double(rating) { return false }
        if let language, summary?.language != language { return false }
        guard let state else { return true }
        let isDone = isDone?(card) ?? card.isDone(positions)
        if state == .watched { return isDone }
        let hasStarted = !isDone && (card.entries.contains { entry in positions[entry.video.id].map { $0.watched || $0.position >= 1 } ?? false } || card.hasLinkStarted(positions))
        return state == .started ? hasStarted : !isDone && !hasStarted
    }

    /// What can be chosen, from what the titles have.
    struct Choices: Equatable, Sendable {
        var genres: [String] = []
        var decades: [Int] = []
        var themes: [String] = []
        var languages: [String] = []

        private static let mostThemes = 60

        init(_ cards: [TitleCard]) {
            let summaries = cards.compactMap(\.summary)
            genres = Set(summaries.flatMap(\.genres)).sorted()
            decades = Set(cards.compactMap(\.year).map { $0 / 10 * 10 }).sorted(by: >)
            languages = Set(summaries.compactMap(\.language)).sorted()
            // Every title has many themes. Only those that several titles share are of use here.
            let counts = summaries.flatMap { $0.themes ?? [] }.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
            themes = counts.filter { $0.value > 1 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(Self.mostThemes).map(\.key).sorted()
        }
    }
}
