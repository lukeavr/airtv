import SwiftUI

/// Movies and shows from The Movie Database. The ones in TorBox are marked, and play from their page.
struct ExploreScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    /// Chosen once, so that the rows stay where they are after watching something.
    @State private var lists: [ExploreList] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 42) {
                PageTitle(text: "Explore")
                HStack(spacing: 21) {
                    Button("Search", systemImage: "magnifyingglass") { navigation.open(.search) }
                    Button("Browse movies", systemImage: "film") { navigation.open(.list(.browse(.init(kind: .movie)))) }
                    Button("Browse TV shows", systemImage: "tv") { navigation.open(.list(.browse(.init(kind: .show)))) }
                    Button("Providers", systemImage: "play.rectangle.on.rectangle") { navigation.open(.providers) }
                }
                .buttonStyle(PillButton())
                .focusSection()
                ForEach(lists, id: \.self) { ExploreRow(list: $0) }
            }
        }
        .scrollIndicators(.hidden)
        .pageLook()
        .onAppear {
            if lists.isEmpty { lists = ExploreList.rows(watched: ExploreList.watched(TitleStore.shared.catalogue, app.positions)) }
        }
    }
}

private struct ExploreRow: View {
    @Environment(TVNavigation.self) private var navigation
    var list: ExploreList
    @State private var loader = ExploreLoader()

    var body: some View {
        Group {
            if loader.titles.isEmpty {
                VStack(alignment: .leading, spacing: 24) {
                    Text(list.title).font(.system(size: 39, weight: .semibold))
                    LoadingOrProblem(loader: loader).frame(height: Measure.poster.height, alignment: .topLeading)
                }
            } else {
                CardRow(title: list.title) {
                    ForEach(loader.titles, id: \.id) { ExploreCard(title: $0) }
                    Button { navigation.open(.list(list)) } label: { CardPicture(url: nil, size: Measure.poster) { NameTile(name: "View all") } }
                        .buttonStyle(CardButton())
                }
            }
        }
        .task { await loader.show(list) }
    }
}

private struct LoadingOrProblem: View {
    var loader: ExploreLoader

    var body: some View {
        if loader.problem != nil {
            VStack(alignment: .leading, spacing: 24) {
                Text("The Movie Database is not responding.").font(.system(size: 32)).foregroundStyle(Color.quiet)
                Button("Try again") { Task { await loader.more() } }.buttonStyle(PillButton())
            }
        } else {
            HStack(spacing: 20) {
                ProgressView()
                Text("Loading").font(.system(size: 32)).foregroundStyle(Color.quiet)
            }
        }
    }
}

/// Every title of a list, with more arriving while scrolling.
private struct ExploreGrid: View {
    var list: ExploreList
    @State private var loader = ExploreLoader()

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            CardGrid {
                ForEach(loader.titles, id: \.id) { title in
                    ExploreCard(title: title).onAppear {
                        if title.id == loader.titles.last?.id { Task { await loader.more() } }
                    }
                }
            }
            if loader.hasMore || loader.problem != nil {
                LoadingOrProblem(loader: loader)
            } else if loader.titles.isEmpty {
                Text("Nothing found").font(.system(size: 38)).foregroundStyle(Color.quiet)
            }
        }
        .task(id: list) { await loader.show(list) }
    }
}

/// One list on its own page. Browsing adds filters.
struct ExploreListScreen: View {
    @State var list: ExploreList

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageTitle(text: list.title)
                if case .browse(let filter) = list {
                    let binding = Binding(get: { filter }, set: { list = .browse($0) })
                    if let provider = filter.provider.flatMap(Provider.named) { providerBar(provider, binding) }
                    filters(binding)
                }
                ExploreGrid(list: list)
            }
        }
        .scrollIndicators(.hidden)
        .pageLook()
    }

    private func providerBar(_ provider: Provider, _ filter: Binding<ExploreList.Filter>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 21) {
                Menu("Change provider") {
                    Picker("Provider", selection: Binding(get: { provider }, set: { filter.wrappedValue = filter.wrappedValue.with($0) })) {
                        ForEach(Provider.all) { Text($0.name).tag($0) }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(PillButton(height: 72))
                if provider.has(.movie) {
                    ForEach([Guess.Kind.show, .movie], id: \.self) { kind in
                        Button(kind == .show ? "TV shows" : "Movies") { filter.wrappedValue = filter.wrappedValue.with(kind) }
                            .buttonStyle(PillButton(isOn: filter.wrappedValue.kind == kind, height: 72))
                    }
                }
            }
            .focusSection()
            Text(provider.note(filter.wrappedValue.kind)).font(.system(size: 28)).foregroundStyle(Color.quiet)
        }
    }

    private func filters(_ filter: Binding<ExploreList.Filter>) -> some View {
        let now = filter.wrappedValue
        let genres = TitleStore.shared.genres[now.kind] ?? [:]
        let count = [now.genre != nil, now.decade != nil, now.theme != nil, now.rating != nil, now.language != nil].count(where: { $0 })
        return FilterRow(count: count) { filter.wrappedValue = now.cleared } content: {
            FilterMenu("Genre", all: "All genres", filter.genre, genres.sorted { $0.value < $1.value }.map(\.key)) { genres[$0] ?? "" }
            FilterMenu("Year", all: "Any year", filter.decade, ExploreList.decades()) { "\(String($0))s" }
            FilterMenu("Theme", all: "All themes", filter.theme, ExploreList.themes, name: themeName)
            FilterMenu("Rating", all: "Any rating", filter.rating, ExploreList.ratings) { "\($0) or higher" }
            FilterMenu("Language", all: "All languages", filter.language, ExploreList.languages, name: languageName)
        }
    }
}

struct ProvidersScreen: View {
    @Environment(TVNavigation.self) private var navigation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                PageTitle(text: "Providers")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 30), count: 4), spacing: 30) {
                    ForEach(Provider.all) { provider in
                        Button { navigation.open(.list(.browse(.init(kind: .show, provider: provider.id)))) } label: {
                            Text(provider.name).font(.system(size: 38, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 130)
                        }
                        .buttonStyle(LineButton())
                    }
                }
                .padding(.vertical, Measure.rowRoom)
            }
        }
        .scrollIndicators(.hidden)
        .pageLook()
    }
}

struct SearchScreen: View {
    @State private var text = ""
    /// The text searched for, once typing pauses.
    @State private var wanted = ""

    var body: some View {
        ScrollView {
            if !wanted.isEmpty { ExploreGrid(list: .search(wanted)) }
        }
        .scrollIndicators(.hidden)
        .searchable(text: $text, prompt: "Search movies and TV shows")
        .pageLook()
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { wanted = text.trimmingCharacters(in: .whitespaces) }
        }
    }
}
