import SwiftUI

/// Movies and shows from The Movie Database. The ones in TorBox are marked, and play from their page.
struct ExploreView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    @State private var search = ""
    /// The text searched for, once typing pauses.
    @State private var wanted = ""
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
                ScrollView {
                    if wanted.isEmpty {
                        rows
                    } else {
                        ExploreGrid(list: .search(wanted)).padding(.horizontal, margin).padding(.vertical, 12)
                    }
                }
                .searchable(text: $search, prompt: "Search movies and TV shows")
                .autocorrectionDisabled()
                .task(id: search) {
                    let text = search.trimmingCharacters(in: .whitespaces)
                    // An emptied field shows the rows again at once.
                    if !text.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
                    if !Task.isCancelled { wanted = text }
                }
            }
        }
        .navigationTitle("Explore")
    }

    private var margin: Double { width == .regular ? 28 : 18 }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 32) {
            HStack(spacing: 12) {
                ForEach([Guess.Kind.movie, .show], id: \.self) { kind in
                    NavigationLink(value: Route.explore(.browse(.init(kind: kind)))) {
                        Label(kind == .movie ? "Movies" : "TV shows", systemImage: kind == .movie ? "film" : "tv").frame(minHeight: 32)
                    }
                    .buttonStyle(.glass)
                    .accessibilityHint("Browse with filters")
                }
            }
            .padding(.horizontal, margin)
            ForEach(ExploreList.rows(watched: ExploreList.watched(TitleStore.shared.catalogue, app.positions)), id: \.self) { ExploreRow(list: $0, margin: margin) }
        }
        .padding(.vertical, 12)
    }
}

/// Fetches a list page by page.
@MainActor
@Observable
final class ExploreLoader {
    private(set) var titles: [TitleSummary] = []
    private(set) var problem: String?
    private(set) var hasMore = true
    @ObservationIgnored private var list: ExploreList?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var isLoading = false

    /// Shows a list from its start. Coming back to the same list keeps what is there.
    func show(_ list: ExploreList) async {
        guard list != self.list || titles.isEmpty else { return }
        if list != self.list { (self.list, titles, page, hasMore, isLoading) = (list, [], 0, true, false) }
        // The first page of a search can hold only people, which are left out.
        repeat { await more() } while titles.isEmpty && hasMore && problem == nil && page < 3 && !Task.isCancelled && list == self.list
    }

    func more() async {
        guard let list, hasMore, !isLoading else { return }
        isLoading = true
        problem = nil
        let result: Result<ExplorePage, Error>
        do { result = .success(try await TitleStore.shared.explore(list, page: page + 1)) } catch { result = .failure(error) }
        // Another list was asked for meanwhile.
        guard list == self.list else { return }
        isLoading = false
        switch result {
        case .success(let found):
            page += 1
            hasMore = found.hasMore
            // A title can move to the next page between two requests.
            let known = Set(titles.map(\.id))
            titles += found.titles.filter { !known.contains($0.id) }
        case .failure(let error):
            if !Task.isCancelled { problem = error.localizedDescription }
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: 20, alignment: .top)], spacing: 24) {
                ForEach(loader.titles, id: \.id) { title in
                    ExploreCard(title: title).onAppear {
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
            VStack(alignment: .leading, spacing: 20) {
                if case .browse(let filter) = list { ExploreFilterBar(filter: Binding(get: { filter }, set: { list = .browse($0) })) }
                ExploreGrid(list: list)
            }
            .padding(.horizontal, width == .regular ? 28 : 18)
            .padding(.vertical, 12)
        }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ExploreCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var title: TitleSummary
    @State private var showsAddons = false
    private let stremio = StremioStore.shared

    var body: some View {
        let catalogue = TitleStore.shared.catalogue
        let isInTorBox = catalogue.known.contains(title.id)
        let isWatched = isInTorBox && catalogue.card(title.id.description)?.isDone(app.positions) == true
        let canAddon = !isInTorBox && stremio.isReady
        ZStack(alignment: .bottomTrailing) {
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
                        if (isInTorBox || canAddon), !isWatched {
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.onAmber, Color.amber).padding(8).accessibilityHidden(true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        Text([title.year.map(String.init), isInTorBox ? "In TorBox" : canAddon ? "Play with addons" : nil].compactMap { $0 }.joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            if canAddon {
                Button {
                    showsAddons = true
                } label: {
                    Image(systemName: "play.fill").font(.headline)
                        .frame(width: 44, height: 44)
                        .background(Color.amber, in: .circle)
                        .foregroundStyle(Color.onAmber)
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("Play \(title.name)")
                .stremioSheet(isPresented: $showsAddons, id: title.id, name: title.name, season: nil, episode: nil) { video in
                    navigation.play(video)
                }
            }
        }
    }
}
