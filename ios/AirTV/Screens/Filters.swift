import SwiftUI

/// The room around filters, in the list of streams and in Explore.
@MainActor
enum FilterRoom {
    static let gap: CGFloat = 16
    /// Beside the cards and the filters in the lists of streams and files.
    static let listMargin: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 20 : 16

    /// From filters to a line of text below them, so that the distance to its capitals is the gap. A line has empty space above those.
    static func above(_ style: UIFont.TextStyle, _ gap: CGFloat = FilterRoom.gap) -> CGFloat {
        let font = UIFont.preferredFont(forTextStyle: style)
        return max(0, gap - (font.ascender - font.capHeight))
    }
}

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
                FilterLabel(text: "Without details", symbol: filter.lacksDetails ? "checkmark" : "questionmark.folder")
            }
            .buttonStyle(CapsuleButton(isOn: filter.lacksDetails))
            .accessibilityAddTraits(filter.lacksDetails ? .isSelected : [])
            .accessibilityHint("Shows what was not found in The Movie Database")
        }
    }
}

/// All, movies or TV shows, on the same frosting as the filters below it.
struct KindPicker: View {
    @Binding var kind: Guess.Kind?
    /// Left out where only one of the two can be shown at a time.
    var hasAll = true

    private static let choices: [(name: String, kind: Guess.Kind?)] = [("All", nil), ("Movies", .movie), ("TV shows", .show)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.choices.filter { hasAll || $0.kind != nil }, id: \.name) { choice in
                let isChosen = choice.kind == kind
                Button { withAnimation(.easeInOut(duration: 0.2)) { kind = choice.kind } } label: {
                    Text(choice.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .filterText(isOn: isChosen)
                        .background { if isChosen { Capsule().fill(Color.accentFill) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(4)
        .filterCard(.capsule)
        .frame(maxWidth: 380)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kind")
    }
}

/// The same for browsing in Explore, where The Movie Database does the filtering.
struct ExploreFilterBar: View {
    @Binding var filter: ExploreList.Filter

    var body: some View {
        let genres = TitleStore.shared.genres[filter.kind] ?? [:]
        FilterRow(count: count, clear: { filter = filter.cleared }) {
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

/// Which provider a page of Explore is about, and whether it shows its movies or its TV shows.
struct ProviderBar: View {
    @Binding var filter: ExploreList.Filter
    var provider: Provider

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Below each other where they do not fit beside each other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { picker.frame(minWidth: 240); menu }
                VStack(alignment: .leading, spacing: 12) { menu; picker }
            }
            Text(provider.note(filter.kind)).font(.footnote).foregroundStyle(Color.onBackground)
        }
    }

    private var menu: some View {
        CapsuleMenu(text: provider.name, symbol: "play.rectangle.on.rectangle", isOn: true, choices: Provider.all.map { choice in
            FilterChoice(name: choice.name, isChosen: choice.id == provider.id) { filter = filter.with(choice) }
        })
        .accessibilityLabel("Provider")
        .accessibilityValue(provider.name)
    }

    @ViewBuilder private var picker: some View {
        if provider.has(.movie) {
            KindPicker(kind: Binding(get: { filter.kind }, set: { if let kind = $0 { filter = filter.with(kind) } }), hasAll: false)
        }
    }
}

/// Which of the addon streams the list shows. Both choices stay for every title until they are changed.
struct StreamFilterBar: View {
    @Binding var filter: StreamFilter
    var list: StreamList
    /// From the edges of the menu to the first and last filter. They scroll through it.
    var margin: CGFloat

    var body: some View {
        // An addon that has been removed since is no choice any more.
        let chosen = Binding(get: { list.usable(filter) }, set: { filter = $0 })
        FilterRow(count: chosen.wrappedValue.count, clear: { filter = StreamFilter() }, margin: margin) {
            FilterMenu("Debrid service", "cloud", all: "All debrid services", chosen.service, list.services(filter), showsAlways: true) { $0.name }
            FilterMenu("Addon", "puzzlepiece.extension", all: "All addons", chosen.addon, list.answers.map(\.address)) { address in
                list.answers.first { $0.address == address }?.name ?? "Stremio addon"
            }
        }
    }
}

private func themeName(_ theme: String) -> String { theme.prefix(1).uppercased() + theme.dropFirst() }
private func languageName(_ code: String) -> String { Locale.current.localizedString(forLanguageCode: code) ?? code }

private struct FilterRow<Content: View>: View {
    var count: Int
    var clear: () -> Void
    var margin: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if count > 0 { Button(action: clear) { FilterLabel(text: "Clear", symbol: "xmark") } }
                content
            }
            .buttonStyle(CapsuleButton())
            .padding(.horizontal, margin)
        }
        // Not those of the list around it.
        .contentMargins(.top, 0, for: .scrollContent)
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
    /// Also without anything to choose yet.
    var showsAlways: Bool
    var name: (Value) -> String

    init(_ title: String, _ symbol: String, all: String, _ chosen: Binding<Value?>, _ values: [Value], showsAlways: Bool = false, name: @escaping (Value) -> String) {
        (self.title, self.symbol, self.all, _chosen, self.values, self.showsAlways, self.name) = (title, symbol, all, chosen, values, showsAlways, name)
    }

    var body: some View {
        if !values.isEmpty || chosen != nil || showsAlways {
            CapsuleMenu(text: chosen.map(name) ?? title, symbol: symbol, isOn: chosen != nil, choices: choices)
                .accessibilityLabel(title)
                .accessibilityValue(chosen.map(name) ?? all)
        }
    }

    private var choices: [FilterChoice] {
        [FilterChoice(name: all, isChosen: chosen == nil) { chosen = nil }]
            + values.map { value in FilterChoice(name: name(value), isChosen: chosen == value) { chosen = value } }
    }
}

/// The symbol and text of a filter. A list would put more space between those of a system label.
struct FilterLabel: View {
    var text: String
    var symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).lineLimit(1)
        }
    }
}

/// A filter that opens a list, as wide as its text. The list belongs to `filterLists()`.
struct CapsuleMenu: View {
    var text: String
    var symbol: String
    var isOn: Bool
    var choices: [FilterChoice]
    @Environment(\.filterList) private var list
    @State private var place = ScreenPlace()

    var body: some View {
        Button { list?.show(choices, below: place) } label: { FilterLabel(text: text, symbol: symbol) }
            .buttonStyle(CapsuleButton(isOn: isOn))
            .background { PlaceMarker(place: place).accessibilityHidden(true) }
            // An addon can answer while the list is open.
            .onChange(of: choices.map(\.name)) { list?.update(choices, for: place) }
    }
}
