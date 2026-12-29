import SwiftUI

/// Movies and shows from The Movie Database. The ones in TorBox are marked, and play from their page.
struct ExploreView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @State private var search = ""
    private let titles = TitleStore.shared

    var body: some View {
        Group {
            if titles.key.isEmpty {
                ContentUnavailableView {
                    Label("Explore movies and TV shows", systemImage: "safari")
                } description: {
                    Text("This needs a free key from The Movie Database.")
                } actions: {
                    Button("Open Settings") { navigation.showsSettings = true }
                }
            } else {
                ZStack {
                    if search.trimmingCharacters(in: .whitespaces).isEmpty { ScrollView { rows } } else { ExploreResults(text: search) }
                }
                .pageSearch($search, prompt: ExploreResults.prompt)
            }
        }
        .placeBackground()
        .placeTitle("Explore")
        .toolbar { TVMenu() }
    }

    private var margin: Double { width == .regular ? 28 : 18 }

    /// From the end of the top bar's frosting to the filters.
    private static let topSpace: CGFloat = 12
    /// From the lowest point of the title's letters, the end of its p, to the end of the system's bar. The iPad's title is drawn 4 points lower.
    private static let belowTitle: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 10 : 14
    /// The space between the title and the filters, which is also the space between the filters and the first heading.
    private static let aroundFilters = belowTitle + FrostedTopBar.extra + topSpace

    private var browsing: some View {
        // In one line where they fit, which they do not on a narrow iPhone or with large text.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { browseButtons }
            ScrollView(.horizontal) { HStack(spacing: 12) { browseButtons } }.scrollIndicators(.hidden).scrollClipDisabled()
        }
    }

    @ViewBuilder private var browseButtons: some View {
        ForEach([Guess.Kind.movie, .show], id: \.self) { kind in
            NavigationLink(value: Route.explore(.browse(.init(kind: kind)))) {
                Label(kind == .movie ? "Movies" : "TV shows", systemImage: kind == .movie ? "film" : "tv").frame(minHeight: 32)
            }
            .buttonStyle(CapsuleButton())
            .accessibilityHint("Browse with filters")
        }
        Menu {
            ForEach(Provider.all) { provider in
                Button(provider.name) { navigation.path.append(.explore(.browse(.init(kind: .show, provider: provider.id)))) }
            }
        } label: {
            Label("Providers", systemImage: "play.rectangle.on.rectangle").frame(minHeight: 32)
        }
        .menuStyle(.button)
        .buttonStyle(CapsuleButton())
        .accessibilityHint("Browse what a service such as Netflix or the BBC has")
    }

    private var rows: some View {
        // Not a lazy stack: SwiftUI can get stuck when one lazy stack holds another, and each row is lazy itself.
        VStack(alignment: .leading, spacing: FilterRoom.above(.title2, Self.aroundFilters)) {
            browsing.padding(.horizontal, margin)
            VStack(alignment: .leading, spacing: 32) {
                ForEach(ExploreList.rows(watched: ExploreList.watched(TitleStore.shared.catalogue, app.positions)), id: \.self) { ExploreRow(list: $0, margin: margin) }
            }
        }
        .padding(.top, Self.topSpace)
        .padding(.bottom, 12)
    }
}

/// What a search of The Movie Database finds.
struct ExploreResults: View {
    @Environment(\.horizontalSizeClass) private var width
    var text: String
    /// The text searched for, once typing pauses.
    @State private var wanted = ""

    static let prompt = "Search movies and TV shows"

    var body: some View {
        ScrollView {
            if wanted.isEmpty {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ExploreGrid(list: .search(wanted)).padding(.horizontal, width == .regular ? 28 : 18).padding(.vertical, 12)
            }
        }
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { wanted = text.trimmingCharacters(in: .whitespaces) }
        }
    }
}

private struct ExploreRow: View {
    var list: ExploreList
    var margin: Double
    @State private var loader = ExploreLoader()
    @ScaledMetric private var width = 150.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: Route.explore(list)) {
                HStack(spacing: 6) {
                    Text(list.title).font(.title2.bold())
                    Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, margin)
            if loader.titles.isEmpty {
                LoadingOrProblem(loader: loader).frame(height: width * 1.5 + 44)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(loader.titles, id: \.id) { ExploreCard(title: $0).frame(width: width) }
                    }
                    .padding(.horizontal, margin)
                }
                .scrollIndicators(.hidden)
            }
        }
        .task { await loader.show(list) }
    }
}

/// Every title of a list, with more arriving while scrolling.
private struct ExploreGrid: View {
    var list: ExploreList
    @State private var loader = ExploreLoader()
    @ScaledMetric private var width = 150.0

    var body: some View {
        VStack(spacing: 24) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width), spacing: 20, alignment: .top)], spacing: 24) {
                ForEach(loader.titles, id: \.id) { title in
                    ExploreCard(title: title).frame(width: width).onAppear {
                        if title.id == loader.titles.last?.id { Task { await loader.more() } }
                    }
                }
            }
            if loader.hasMore || loader.problem != nil {
                LoadingOrProblem(loader: loader).frame(minHeight: 120)
            } else if loader.titles.isEmpty {
                ContentUnavailableView("Nothing found", systemImage: "magnifyingglass")
            }
        }
        .task(id: list) { await loader.show(list) }
    }
}

private struct LoadingOrProblem: View {
    var loader: ExploreLoader

    var body: some View {
        Group {
            if let problem = loader.problem {
                VStack(spacing: 10) {
                    Text(problem).foregroundStyle(.secondary)
                    Button("Try again") { Task { await loader.more() } }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// One list on its own page. Browsing adds filters.
struct ExploreListView: View {
    @Environment(\.horizontalSizeClass) private var width
    @State var list: ExploreList

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FilterRoom.gap) {
                if case .browse(let filter) = list {
                    let binding = Binding(get: { filter }, set: { list = .browse($0) })
                    if let provider = filter.provider.flatMap(Provider.named) { ProviderBar(filter: binding, provider: provider) }
                    ExploreFilterBar(filter: binding)
                }
                ExploreGrid(list: list)
            }
            .padding(.horizontal, width == .regular ? 28 : 18)
            .padding(.vertical, 12)
        }
        .pageBackground(isGrouped: false)
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchesPlace()
    }
}

private struct ExploreCard: View {
    @Environment(AppModel.self) private var app
    var title: TitleSummary

    var body: some View {
        let catalogue = TitleStore.shared.catalogue
        // A title in the library has files, seasons and marks; one that is not has only what Explore found.
        let card = catalogue.card(title.id.description)
            ?? catalogue.cards.first { $0.summary?.id == title.id }
            ?? TitleStore.shared.card(title.id.description)
            ?? TitleCard(id: title.id.description, kind: title.id.kind, name: title.name, year: title.year, summary: title)
        let isInTorBox = !card.entries.isEmpty || catalogue.known.contains(title.id)
        let isWatched = isInTorBox && card.isDone(app.positions)
        // The library card's season count, as on a library poster. Nothing is asked of The Movie Database for Explore.
        let seasons = title.id.kind == .show ? card.seasons.count : 0
        let detail = [title.year.map(String.init), seasons > 0 ? (seasons == 1 ? "1 season" : "\(seasons) seasons") : nil, isInTorBox ? "In TorBox" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        NavigationLink(value: Route.title(title.id.description)) {
            VStack(alignment: .leading, spacing: 8) {
                Picture(url: title.poster.flatMap { MovieDatabase.picture($0, .poster) }) {
                    VStack(spacing: 14) {
                        Image(systemName: title.id.kind == .show ? "tv" : "film").font(.title).foregroundStyle(.secondary)
                        Text(title.name).font(.headline).multilineTextAlignment(.center).lineLimit(5)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
                }
                .aspectRatio(2 / 3, contentMode: .fit)
                .watchedMark(isWatched)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(alignment: .topTrailing) {
                    if isInTorBox, !isWatched {
                        Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.onAccent, Color.accentFill).padding(8).accessibilityHidden(true)
                    }
                }
                ZStack(alignment: .topLeading) {
                    // Reserves room for three lines of name and one line of details, without drawing anything.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Title\nTitle\nTitle").font(.subheadline.weight(.medium)).lineLimit(3)
                        Text(verbatim: "Details").font(.footnote).lineLimit(1)
                    }
                    .hidden()
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(3)
                        if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.onBackground).lineLimit(1) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Explore cards have no Change this title. A title that is not in TorBox offers only Add to Library and the addons.
        .modifier(CardMenu(card: card, showsMatch: false))
        .accessibilityElement(children: .combine)
    }
}
