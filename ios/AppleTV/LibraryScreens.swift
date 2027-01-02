import SwiftUI

/// The first page: what to continue with, and the library.
struct HomeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    private let titles = TitleStore.shared
    private let hub = TVModel.shared

    private static let most = 24

    var body: some View {
        let cards = titles.shown
        let newest = cards.sorted { $0.added > $1.added }
        let shelf = app.continueWatching
        let home = Homes.shared.current.tv
        // Seven buttons leave no room for the name of the TV. It is in Settings.
        TitledPage(title: "AirTV", showsProfile: true, refresh: refresh, isRefreshing: app.isRefreshing) {
            if !titles.key.isEmpty {
                Button("Search") { navigation.open(.search) }
                Button("Explore") { navigation.open(.explore) }
            }
            if home.showsYouTube { Button("YouTube") { openYouTube() } }
            if home.showsTwitch { Button("Twitch") { openTwitch() } }
            Button("Settings") { navigation.open(.settings) }
            Menu("More") {
                Button("All titles") { navigation.open(.all(nil)) }
                if cards.contains(where: { $0.kind == .show && !$0.isCollection }) { Button("TV shows") { navigation.open(.all(.show)) } }
                if cards.contains(where: { $0.kind == .movie && !$0.isCollection }) { Button("Movies") { navigation.open(.all(.movie)) } }
                if cards.contains(where: \.isCollection) { Button("Other videos") { navigation.open(.others) } }
            }
            .menuStyle(.button)
        } content: {
            if !shelf.isEmpty { CardRow(title: "Continue Watching") { ForEach(shelf) { ShelfCard(item: $0) } } }
            row("Recently added", newest, .all(nil))
            row("TV shows", newest.filter { $0.kind == .show && !$0.isCollection }, .all(.show))
            row("Movies", newest.filter { $0.kind == .movie && !$0.isCollection }, .all(.movie))
            row("Other videos", newest.filter(\.isCollection), .others)
            if cards.isEmpty {
                if LocalStore.shared.source == .local {
                    Text("Your local library is empty. Hold the middle of the remote on a movie or show, then choose Add to Library.")
                        .font(.system(size: 38)).foregroundStyle(Color.quiet)
                } else {
                    Text(titles.isReady ? "There are no videos in TorBox." : "Loading").font(.system(size: 38)).foregroundStyle(Color.quiet)
                }
            }
        }
        .pageLook()
    }

    @ViewBuilder
    private func row(_ title: String, _ cards: [TitleCard], _ page: Page) -> some View {
        if !cards.isEmpty {
            CardRow(title: title) {
                ForEach(cards.prefix(Self.most)) { PosterCard(card: $0) }
                if cards.count > Self.most {
                    Button { navigation.open(page) } label: {
                        CardPicture(url: nil, size: Measure.poster) { NameTile(name: "View all \(cards.count)") }
                    }
                    .buttonStyle(CardButton())
                }
            }
        }
    }

    /// YouTube plays in its own app, on this TV and on the LG TV.
    private func openYouTube() {
        guard let url = URL(string: "youtube://") else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened { navigation.say("YouTube is not installed. Get it from the App Store.") }
        }
    }

    /// Twitch's own app, or the live channels, as chosen in Settings.
    private func openTwitch() {
        guard Homes.shared.current.tv.twitch.opens == .app, let url = URL(string: "twitch://open") else { return navigation.open(.twitch) }
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened { navigation.say("Twitch did not open. Get its app from the App Store, or choose live channels in Settings, Twitch.") }
        }
    }

    private func refresh() {
        guard !app.isRefreshing else { return }
        Task {
            await app.pullToRefresh()
            if app.needsNewKey {
                navigation.say("TorBox refused the key. Connect your iPad or iPhone once more.")
            } else if app.isOffline {
                navigation.say("This Apple TV is offline.")
            } else if let problem = app.problems.first {
                navigation.say(problem)
            } else if hub.connected == 0 {
                navigation.say("The library is up to date. Open AirTV on your iPad or iPhone to bring new names and choices over too.")
            } else {
                navigation.say("The library is up to date.")
            }
        }
    }
}

/// Chooses which library this Apple TV shows. The iPad and iPhone have this in Settings.
struct SourceMenu: View {
    var body: some View {
        @Bindable var local = LocalStore.shared
        Menu(local.source.title, systemImage: local.source == .local ? "bookmark" : "shippingbox") {
            Picker("Show", selection: $local.source) { ForEach(LibrarySource.allCases) { Text($0.title).tag($0) } }
        }
        .menuStyle(.button)
    }
}

/// Every title, narrowed down with filters.
struct AllScreen: View {
    @Environment(AppModel.self) private var app
    @State private var filter: TitleFilter
    private let othersOnly: Bool

    init(kind: Guess.Kind?, othersOnly: Bool = false) {
        _filter = State(initialValue: TitleFilter(kind: kind))
        self.othersOnly = othersOnly
    }

    var body: some View {
        let all = TitleStore.shared.shown.filter { !othersOnly || $0.isCollection }.sorted { $0.added > $1.added }
        let shown = all.filter { filter.shows($0, app.positions, isDone: { TitleStore.shared.isDone($0) }) }
        TitledPage(
            title: othersOnly ? "Other videos" : filter.kind == .show ? "TV shows" : filter.kind == .movie ? "Movies" : "All titles",
            detail: shown.count == all.count ? "\(all.count)" : "\(shown.count) of \(all.count)", spacing: 10, showsProfile: true
        ) {
            if !othersOnly { filters(TitleFilter.Choices(all)) }
            if shown.isEmpty {
                Text("Nothing matches these filters.").font(.system(size: 38)).foregroundStyle(Color.quiet).padding(.top, 60)
            } else {
                CardGrid { ForEach(shown) { PosterCard(card: $0) } }
            }
        }
        .pageLook()
    }

    private func filters(_ choices: TitleFilter.Choices) -> some View {
        FilterRow(count: filter.count) { filter = TitleFilter(kind: filter.kind) } content: {
            FilterMenu("Kind", all: "Movies and TV shows", $filter.kind, [.movie, .show]) { $0 == .movie ? "Movies" : "TV shows" }
            FilterMenu("Genre", all: "All genres", $filter.genre, choices.genres) { $0 }
            FilterMenu("Year", all: "Any year", $filter.decade, choices.decades) { "\(String($0))s" }
            FilterMenu("Theme", all: "All themes", $filter.theme, choices.themes, name: themeName)
            FilterMenu("Rating", all: "Any rating", $filter.rating, ExploreList.ratings) { "\($0) or higher" }
            FilterMenu("Language", all: "All languages", $filter.language, choices.languages, name: languageName)
            FilterMenu("Watched", all: "Watched or not", $filter.state, TitleFilter.State.allCases) { $0.name }
            Button("Without details", systemImage: filter.lacksDetails ? "checkmark" : "questionmark.folder") { filter.lacksDetails.toggle() }
                .buttonStyle(PillButton(isOn: filter.lacksDetails, height: 72))
        }
    }
}

/// Seven posters beside each other, with more rows as they are reached.
struct CardGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(Measure.poster.width), spacing: Measure.gap, alignment: .top), count: 7), alignment: .leading, spacing: 36) {
            content
        }
        .padding(.vertical, Measure.rowRoom)
        .focusSection()
    }
}

// MARK: Filters

func themeName(_ theme: String) -> String { theme.prefix(1).uppercased() + theme.dropFirst() }
func languageName(_ code: String) -> String { Locale.current.localizedString(forLanguageCode: code) ?? code }

struct FilterRow<Content: View>: View {
    var count: Int
    var clear: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 21) {
                if count > 0 { Button("Clear", systemImage: "xmark", action: clear) }
                content
            }
            .buttonStyle(PillButton(height: 72))
            .padding(.vertical, Measure.rowRoom)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .focusSection()
    }
}

/// Which of the addon streams the list shows. Both choices stay for every title until they are changed.
struct StreamFilterBar: View {
    @Binding var filter: StreamFilter
    var list: StreamList

    var body: some View {
        // An addon that has been removed since is no choice any more.
        let chosen = Binding(get: { list.usable(filter) }, set: { filter = $0 })
        FilterRow(count: chosen.wrappedValue.count, clear: { filter = StreamFilter() }) {
            FilterMenu("Debrid service", all: "All debrid services", chosen.service, list.services(filter), showsAlways: true) { $0.name }
            FilterMenu("Addon", all: "All addons", chosen.addon, list.answers.map(\.address)) { address in
                list.answers.first { $0.address == address }?.name ?? "Stremio addon"
            }
        }
    }
}

struct FilterMenu<Value: Hashable>: View {
    var title: String
    var all: String
    @Binding var chosen: Value?
    var values: [Value]
    /// Also without anything to choose yet.
    var showsAlways: Bool
    var name: (Value) -> String

    init(_ title: String, all: String, _ chosen: Binding<Value?>, _ values: [Value], showsAlways: Bool = false, name: @escaping (Value) -> String) {
        (self.title, self.all, _chosen, self.values, self.showsAlways, self.name) = (title, all, chosen, values, showsAlways, name)
    }

    var body: some View {
        if !values.isEmpty || chosen != nil || showsAlways {
            Menu {
                Picker(title, selection: $chosen) {
                    Text(all).tag(Value?.none)
                    ForEach(values, id: \.self) { Text(name($0)).tag(Value?.some($0)) }
                }
            } label: {
                Text(chosen.map(name) ?? title)
            }
            .menuStyle(.button)
            .buttonStyle(PillButton(isOn: chosen != nil, height: 72))
            .accessibilityLabel(title)
            .accessibilityValue(chosen.map(name) ?? all)
        }
    }
}

// MARK: Addons

struct AddonsScreen: View {
    @Environment(TVNavigation.self) private var navigation
    @State private var address = ""
    @State private var isAdding = false
    /// The one to remove, once that has been confirmed.
    @State private var leaving: String?
    private let stremio = StremioStore.shared

    var body: some View {
        TitledPage(title: "Stremio addons", spacing: 30) {
            Text(stremio.isReady ? "Addons are read-only. Only the names of titles are sent to them."
                : "No addons added yet. Add one here or in AirTV on your iPad or iPhone.")
                .font(.system(size: 32)).foregroundStyle(Color.quiet)
            HStack(spacing: 21) {
                TextField("Addon address", text: $address).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never).onSubmit { add() }
                    .frame(maxWidth: 1200)
                Button(isAdding ? "Checking the addon…" : "Add addon") { add() }.buttonStyle(PillButton())
                    .disabled(isAdding || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .focusSection()
            ForEach(stremio.addons, id: \.self) { addon in
                let name = stremio.names[addon] ?? "Stremio addon"
                HStack(spacing: 21) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name).font(.system(size: 38, weight: .semibold))
                        // The rest of the address can hold a key.
                        Text(stremio.problems[addon] ?? URL(string: addon)?.host() ?? "").font(.system(size: 28)).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    Button(stremio.checking.contains(addon) ? "Checking" : "Test") { test(addon, name) }
                    Button("Remove") { leaving = addon }
                }
                .buttonStyle(PillButton())
                .padding(30)
                .background(Color.card, in: .rect(cornerRadius: 36))
                .focusSection()
            }
        }
        .pageLook()
        .alert("Remove \(leaving.flatMap { stremio.names[$0] } ?? "this addon")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { addon in
            Button("Remove", role: .destructive) { stremio.remove(addon) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It is also removed from the iPhones and iPads linked to this TV.")
        }
    }

    private func add() {
        guard !isAdding, !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                let name = try await stremio.add(address)
                address = ""
                navigation.say("\(name) was added.")
            } catch {
                navigation.say(error.localizedDescription)
            }
        }
    }

    private func test(_ addon: String, _ name: String) {
        Task {
            await stremio.test(addon)
            navigation.say(stremio.problems[addon] ?? "\(stremio.names[addon] ?? name) is answering.")
        }
    }
}
