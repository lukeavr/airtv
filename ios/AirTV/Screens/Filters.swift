import SwiftUI

/// Buttons that narrow the library down. Each one opens a list.
struct FilterBar: View {
    @Binding var filter: TitleFilter
    var choices: TitleFilter.Choices

    var body: some View {
        FilterRow(count: filter.count, clear: { filter = TitleFilter(kind: filter.kind) }) {
            FilterMenu("Genre", "theatermasks", all: "All genres", $filter.genre, choices.genres) { $0 }
            FilterMenu("Year", "calendar", all: "Any year", $filter.decade, choices.decades) { "\(String($0))s" }
            FilterMenu("Theme", "sparkles", all: "All themes", $filter.theme, choices.themes, name: themeName)
            FilterMenu("Rating", "star", all: "Any rating", $filter.rating, ExploreList.ratings) { "\($0) or higher" }
            FilterMenu("Language", "globe", all: "All languages", $filter.language, choices.languages, name: languageName)
            FilterMenu("Watched", "checkmark.circle", all: "Watched or not", $filter.state, TitleFilter.State.allCases) { $0.name }
            Button { filter.lacksDetails.toggle() } label: {
                Label("Without details", systemImage: filter.lacksDetails ? "checkmark" : "questionmark.folder")
            }
            .foregroundStyle(filter.lacksDetails ? Color.accentLine : .primary)
            .accessibilityHint("Shows what was not found in The Movie Database")
        }
    }
}

/// The same for browsing in Explore, where The Movie Database does the filtering.
struct ExploreFilterBar: View {
    @Binding var filter: ExploreList.Filter

    var body: some View {
        let genres = TitleStore.shared.genres[filter.kind] ?? [:]
        FilterRow(count: count, clear: { filter = .init(kind: filter.kind) }) {
            FilterMenu("Genre", "theatermasks", all: "All genres", $filter.genre, genres.sorted { $0.value < $1.value }.map(\.key)) { genres[$0] ?? "" }
            FilterMenu("Year", "calendar", all: "Any year", $filter.decade, ExploreList.decades()) { "\(String($0))s" }
            FilterMenu("Theme", "sparkles", all: "All themes", $filter.theme, ExploreList.themes, name: themeName)
            FilterMenu("Rating", "star", all: "Any rating", $filter.rating, ExploreList.ratings) { "\($0) or higher" }
            FilterMenu("Language", "globe", all: "All languages", $filter.language, ExploreList.languages, name: languageName)
        }
    }

    private var count: Int {
        [filter.genre != nil, filter.decade != nil, filter.theme != nil, filter.rating != nil, filter.language != nil].count(where: { $0 })
    }
}

private func themeName(_ theme: String) -> String { theme.prefix(1).uppercased() + theme.dropFirst() }
private func languageName(_ code: String) -> String { Locale.current.localizedString(forLanguageCode: code) ?? code }

private struct FilterRow<Content: View>: View {
    var count: Int
    var clear: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if count > 0 { Button("Clear", systemImage: "xmark", action: clear) }
                content
            }
            .lineLimit(1)
            .menuStyle(.button)
            .buttonStyle(CapsuleButton())
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct FilterMenu<Value: Hashable>: View {
    var title: String
    var symbol: String
    var all: String
    @Binding var chosen: Value?
    var values: [Value]
    var name: (Value) -> String

    init(_ title: String, _ symbol: String, all: String, _ chosen: Binding<Value?>, _ values: [Value], name: @escaping (Value) -> String) {
        (self.title, self.symbol, self.all, _chosen, self.values, self.name) = (title, symbol, all, chosen, values, name)
    }

    var body: some View {
        if !values.isEmpty || chosen != nil {
            Menu {
                Picker(title, selection: $chosen) {
                    Text(all).tag(Value?.none)
                    ForEach(values, id: \.self) { Text(name($0)).tag(Value?.some($0)) }
                }
            } label: {
                Label(chosen.map(name) ?? title, systemImage: symbol)
            }
            .foregroundStyle(chosen == nil ? .primary : Color.accentLine)
            .accessibilityLabel(title)
            .accessibilityValue(chosen.map(name) ?? all)
        }
    }
}
