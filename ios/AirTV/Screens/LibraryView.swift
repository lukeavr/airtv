import SwiftUI

/// The library, or one of the other places in the bottom bar.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    var section: LibrarySection
    @State private var search = ""
    @State private var filter = TitleFilter()
    private let titles = TitleStore.shared

    private static let recentLimit = 60
    /// From the end of the top bar's frosting to the first heading. The frosting then ends half way between the page's title and that heading:
    /// the title's letters end 14 to 21 points above the system's bar edge, and `FrostedTopBar.extra` comes on top of that. The iPad's title is drawn 4 points lower.
    private static let topSpace: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 16 : 20

    var body: some View {
        // Not a group: the search field around it has to stay the same view when the results replace the page.
        ZStack {
            if isSearching {
                LibraryResults(text: search, isTorBox: section == .folders)
            } else if section == .folders {
                List {
                    Group { notices }.cardRows()
                    if app.library.items.isEmpty { empty.onWallpaper() } else { ForEach(app.settings.sort.sorted(app.library.items)) { ItemRow(item: $0) }.cardRows() }
                }
                .cardList()
            } else {
                ScrollView {
                    // Not a lazy stack: SwiftUI can get stuck when one lazy stack holds another, and the grid is lazy itself.
                    VStack(alignment: .leading, spacing: 28) {
                        // Only when there is one: an empty stack still gets the space below it.
                        if hasNotices { VStack(alignment: .leading, spacing: 12) { notices } }
                        // Continue Watching belongs to both libraries.
                        if section != .continueWatching, isLocal, titles.localCards.isEmpty {
                            if section == .library { continueRow }
                            emptyLocal
                        } else if !isLocal, titles.catalogue.cards.isEmpty { empty } else { cards }
                    }
                    .padding(.horizontal, margin)
                    .padding(.top, Self.topSpace)
                    .padding(.bottom, 12)
                }
            }
        }
        .placeBackground(isGrouped: section == .folders || isSearching)
        .placeTitle(section.title, isList: section == .folders)
        .pageSearch($search, prompt: LibraryResults.prompt)
        .refreshable { await app.pullToRefresh() }
        .toolbar {
            if section == .library { TVMenu() }
            if section == .library || section == .folders { SortMenu() }
        }
    }

    private var isLocal: Bool { LocalStore.shared.source == .local }
    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }
    private var margin: Double { width == .regular ? 28 : 18 }

    // MARK: Messages

    /// Whether `notices` shows anything.
    private var hasNotices: Bool {
        app.isOffline || !app.problems.isEmpty || app.needsNewKey || section == .library && (titles.key.isEmpty || titles.waiting > 0)
    }

    @ViewBuilder
    private var notices: some View {
        if app.isOffline { Label("Offline", systemImage: "wifi.slash").foregroundStyle(Color.onBackground) }
        ForEach(app.problems, id: \.self) { problem in
            VStack(alignment: .leading) {
                Text(problem)
                Text("Your saved library is still here.").foregroundStyle(.secondary)
                Button("Try again") { Task { await app.pullToRefresh() } }
            }
        }
        if app.needsNewKey {
            VStack(alignment: .leading) {
                Text("TorBox did not accept your key.")
                Button("Enter a new key") { navigation.showsSettings = true }
            }
        }
        if section == .library {
            if titles.key.isEmpty {
                VStack(alignment: .leading) {
                    Text("Add a free key from The Movie Database to see posters and descriptions.")
                    Button("Open Settings") { navigation.showsSettings = true }
                }
            } else if titles.waiting > 0 {
                Label("Finding details for \(titles.waiting) titles", systemImage: "sparkle.magnifyingglass").foregroundStyle(Color.onBackground)
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if app.isRefreshing || !titles.isReady || !app.hasLibrary && app.problems.isEmpty && !app.isOffline {
            ProgressView("Loading your library").frame(maxWidth: .infinity, minHeight: 200).listRowBackground(Color.clear)
        } else {
            ContentUnavailableView {
                Label("No videos in TorBox yet", systemImage: "tray")
            } actions: {
                Button("Refresh") { Task { await app.pullToRefresh() } }
            }
            .listRowBackground(Color.clear)
        }
    }

    private var emptyLocal: some View {
        ContentUnavailableView {
            Label("Your local library is empty", systemImage: "bookmark")
        } description: {
            Text("Touch and hold a movie or show, then choose Add to Library.").foregroundStyle(Color.onBackground)
        } actions: {
            if !titles.key.isEmpty { Button("Open Explore") { navigation.section = .explore } }
            Button("Show the TorBox library") { LocalStore.shared.source = .torBox }
        }
    }

    // MARK: Cards

    @ViewBuilder
    private var cards: some View {
        switch section {
        case .library:
            continueRow
            filters
            let visible = shown
            if visible.isEmpty {
                ContentUnavailableView {
                    Label("Nothing matches these filters", systemImage: "line.3.horizontal.decrease")
                } actions: {
                    Button("Clear the filters") { filter = TitleFilter() }
                }
            } else {
                CardGrid(cards: visible)
            }
        case .continueWatching:
            let watching = app.continueWatching
            if watching.isEmpty {
                ContentUnavailableView("Nothing to continue yet", systemImage: "clock")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 20, alignment: .top)], spacing: 24) {
                    ForEach(watching) { ShelfCard(item: $0) }
                }
            }
        case .recent:
            CardGrid(cards: Array(titles.shown.sorted { ($0.added, $1.name) > ($1.added, $0.name) }.prefix(Self.recentLimit)))
        case .folders, .explore, .youTube, .twitch, .settings:
            EmptyView()
        }
    }

    @ViewBuilder
    private var continueRow: some View {
        let watching = app.continueWatching
        if !watching.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Continue Watching").font(.title2.bold())
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(watching) { ShelfCard(item: $0).frame(width: width == .regular ? 280 : 240) }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 14) {
            KindPicker(kind: $filter.kind)
            FilterBar(filter: $filter, choices: .init(titles.shown))
        }
    }

    private var shown: [TitleCard] {
        app.settings.sort.sorted(titles.shown.filter { filter.shows($0, app.positions, isDone: { titles.isDone($0) }) })
    }
}

/// What a search of the whole library finds: titles first, then files and folders. The local library has titles only.
struct LibraryResults: View {
    @Environment(AppModel.self) private var app
    var text: String
    /// Whether to search TorBox, whichever library is chosen.
    var isTorBox = false
    /// Nil until the first search has finished.
    @State private var found: Found?

    static let prompt = "Search your videos"
    private static let resultLimit = 200

    var body: some View {
        List { results }
            .cardList()
            .task(id: Search(text: text, videos: app.library.videos.count, titles: searched?.count)) {
                // A new letter cancels this, so a search only starts when typing pauses for a moment.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                let (wanted, local, catalogue) = (text, searched, TitleStore.shared.catalogue)
                async let files = app.search(wanted)
                let cards = await Task.detached { Catalogue.search(wanted, in: local ?? catalogue.cards) }.value
                let all = await files
                let result = Found(cards: cards, files: local == nil ? all : [])
                if !Task.isCancelled { found = result }
            }
    }

    private struct Search: Equatable {
        var text: String
        var videos: Int
        var titles: Int?
    }

    /// The titles of the local library, when that is the one to search.
    private var searched: [TitleCard]? { !isTorBox && LocalStore.shared.source == .local ? TitleStore.shared.localCards : nil }

    private struct Found {
        var cards: [TitleCard]
        var files: [LibraryItem]
    }

    @ViewBuilder
    private var results: some View {
        if let found {
            if found.cards.isEmpty, found.files.isEmpty {
                ContentUnavailableView.search(text: text).onWallpaper().listRowBackground(Color.clear)
            }
            if !found.cards.isEmpty {
                Section { ForEach(found.cards.prefix(Self.resultLimit)) { CardRow(card: $0) }.cardRows() } header: { Text("Titles").onWallpaper() }
            }
            if !found.files.isEmpty {
                Section {
                    Group {
                        ForEach(found.files.prefix(Self.resultLimit)) { ItemRow(item: $0, showsFolder: true) }
                        if found.files.count > Self.resultLimit {
                            Text("Showing \(Self.resultLimit) of \(found.files.count). Type more to narrow this down.").foregroundStyle(.secondary)
                        }
                    }
                    .cardRows()
                } header: {
                    Text("Files and folders").onWallpaper()
                }
            }
        }
    }
}

struct FolderView: View {
    @Environment(AppModel.self) private var app
    var id: String

    var body: some View {
        if let folder = app.library.folder(id) {
            List { ForEach(app.settings.sort.sorted(folder.items)) { ItemRow(item: $0) }.cardRows() }
                .pageBackground()
                .pageTitle(folder.name)
                .navigationBarTitleDisplayMode(.inline)
                .searchesPlace()
                .toolbar { SortMenu() }
                .refreshable { await app.pullToRefresh() }
        } else {
            ContentUnavailableView("This folder is no longer in TorBox", systemImage: "folder").pageBackground(isGrouped: false)
        }
    }
}

/// Videos with similar names, wherever they are in TorBox.
struct CollectionView: View {
    @Environment(AppModel.self) private var app
    var id: String

    var body: some View {
        if let card = TitleStore.shared.catalogue.card(id) {
            List { ForEach(card.entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) }) { VideoRow(video: $0) }.cardRows() }
                .pageBackground()
                .pageTitle(card.name)
                .navigationBarTitleDisplayMode(.inline)
                .searchesPlace()
                .toolbar {
                    Menu("More", systemImage: "ellipsis") {
                        WatchedButtons(card: card, range: .all)
                    }
                }
                .refreshable { await app.pullToRefresh() }
        } else {
            ContentUnavailableView("These videos have moved to another title", systemImage: "folder").pageBackground(isGrouped: false)
        }
    }
}

struct SortMenu: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $settings.sort) {
                ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
            }
        }
    }
}

// MARK: Rows

struct ItemRow: View {
    var item: LibraryItem
    var showsFolder = false

    var body: some View {
        switch item {
        case .folder(let folder):
            NavigationLink(value: Route.folder(folder.id)) {
                LabeledContent {
                    Text(folder.videoCount == 1 ? "1 video" : "\(folder.videoCount) videos")
                } label: {
                    Label(folder.name, systemImage: "folder").foregroundStyle(.primary)
                }
            }
        case .video(let video):
            VideoRow(video: video, showsFolder: showsFolder)
        case .other(let file):
            LabeledContent {
                Text(file.size, format: .byteCount(style: .file))
            } label: {
                Label(file.name, systemImage: "doc")
            }
            .foregroundStyle(.secondary)
        }
    }
}

struct VideoRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var video: Video
    var showsFolder = false

    var body: some View {
        let record = app.positions[video.id]
        let started = record.map { !$0.watched && $0.position >= 1 } ?? false
        let name = TitleStore.shared.name(of: video)
        Button { navigation.play(video) } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).foregroundStyle(.primary)
                    Text(details(record, started: started, name)).font(.subheadline).foregroundStyle(.secondary)
                    if started, let record { ProgressLine(share: record.share).padding(.top, 2) }
                }
                Spacer(minLength: 0)
                if record?.watched == true {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentLine).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .videoMenu(video)
    }

    private func details(_ record: PositionRecord?, started: Bool, _ name: String) -> String {
        var parts: [String] = []
        if record?.watched == true { parts.append("Watched") }
        if started, let record { parts.append(timeLeft(record.timeLeft)) }
        if showsFolder, video.folderName != name { parts.append(video.folderName) }
        // Two files of one movie have the same name, so the quality tells them apart.
        parts.append(video.detail)
        return parts.joined(separator: ", ")
    }
}

extension View {
    /// What touch and hold offers on a video. `continuing` is for the cards of Continue Watching, which put Play and Go to show first.
    func videoMenu(_ video: Video, continuing: Bool = false) -> some View { modifier(VideoMenu(video: video, continuing: continuing)) }
}

/// What touch and hold offers on a video.
private struct VideoMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var video: Video
    /// Whether the menu offers the show's page, and Play first, as it does in Continue Watching.
    var continuing = false
    @State private var showsFileName = false
    @State private var choice: StremioChoice?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                let record = app.positions[video.id]
                let card = TitleStore.shared.card(of: video)
                let place = TitleStore.shared.place(of: video)
                let isLink = video.id.kind == .link
                if continuing {
                    if StremioStore.shared.canOpen(video) {
                        Button("Play from the beginning", systemImage: "backward.end") { navigation.play(video, from: 0) }
                    }
                    LibraryButton(card?.summary)
                    if let card, card.kind == .show {
                        Button("Go to show", systemImage: "tv") { navigation.path.append(card.route) }
                    }
                } else {
                    LibraryButton(card?.summary)
                }
                TorBoxButton(card: card, place: place)
                StremioAddonsButton(choice: isLink ? .of(video, name: card?.name ?? video.folderName) : .of(card, place: place)) { choice = $0 }
                if !continuing {
                    Button("Play from the beginning", systemImage: "backward.end") { navigation.play(video, from: 0) }
                }
                if let card, !isLink {
                    WatchedButtons(card: card, range: place.map { .place($0) } ?? .all)
                } else if record?.watched == true {
                    Button("Mark as unwatched", systemImage: "circle") { app.mark(video, watched: false) }
                } else {
                    Button("Mark as watched", systemImage: "checkmark.circle") { app.mark(video, watched: true) }
                }
                if app.isContinuing(video) {
                    Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
                }
                Button("Show original file name", systemImage: "doc") { showsFileName = true }
            }
            .stremioChoice($choice)
            .alert("Original file name", isPresented: $showsFileName) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(video.fileName)
            }
    }
}
