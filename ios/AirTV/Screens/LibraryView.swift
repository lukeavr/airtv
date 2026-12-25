import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    var section: LibrarySection
    @State private var search = ""
    /// Nil until the first search has finished.
    @State private var found: [LibraryItem]?

    private static let resultLimit = 200

    var body: some View {
        List {
            notices
            if isSearching {
                results
            } else {
                switch section {
                case .library: library
                case .continueWatching: videos(app.continueWatching, empty: "Nothing to continue yet", symbol: "clock")
                case .recent: videos(app.library.recentlyAdded, empty: "No videos in TorBox yet", symbol: "tray")
                }
            }
        }
        .navigationTitle(section.title)
        .searchable(text: $search, prompt: "Search your videos")
        .autocorrectionDisabled()
        .task(id: Search(text: search, videos: app.library.videos.count)) {
            guard isSearching else { return found = nil }
            // A new letter cancels this, so a search only starts when typing pauses for a moment.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let result = await app.search(search)
            if !Task.isCancelled { found = result }
        }
        .refreshable { await app.pullToRefresh() }
        .toolbar {
            if section == .library { SortMenu() }
            if width == .compact {
                Button("Settings", systemImage: "slider.horizontal.3") { navigation.showsSettings = true }
            }
        }
    }

    private struct Search: Equatable {
        var text: String
        var videos: Int
    }

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    @ViewBuilder
    private var notices: some View {
        if app.isOffline { Label("Offline", systemImage: "wifi.slash").foregroundStyle(.secondary) }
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
    }

    @ViewBuilder
    private var library: some View {
        let watching = app.continueWatching
        if !watching.isEmpty {
            Section("Continue Watching") {
                if width == .regular {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(watching) { ContinueCard(video: $0) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(watching.prefix(3)) { VideoRow(video: $0, showsFolder: true) }
                    if watching.count > 3 {
                        NavigationLink("Show all") { AllContinueWatching() }
                    }
                }
            }
            .headerProminence(.increased)
        }
        if !app.library.items.isEmpty {
            Section("Folders") {
                ForEach(app.settings.sort.sorted(app.library.items)) { ItemRow(item: $0) }
            }
            .headerProminence(.increased)
        } else if app.isRefreshing || !app.hasLibrary && app.problems.isEmpty && !app.isOffline {
            ProgressView("Loading your library").frame(maxWidth: .infinity).listRowBackground(Color.clear)
        } else {
            ContentUnavailableView {
                Label("No videos in TorBox yet", systemImage: "tray")
            } actions: {
                Button("Refresh") { Task { await app.pullToRefresh() } }
            }
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func videos(_ videos: [Video], empty: String, symbol: String) -> some View {
        if videos.isEmpty {
            ContentUnavailableView(empty, systemImage: symbol).listRowBackground(Color.clear)
        } else {
            ForEach(videos) { VideoRow(video: $0, showsFolder: true) }
        }
    }

    @ViewBuilder
    private var results: some View {
        if let found {
            if found.isEmpty {
                ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
            } else {
                ForEach(found.prefix(Self.resultLimit)) { ItemRow(item: $0, showsFolder: true) }
                if found.count > Self.resultLimit {
                    Text("Showing \(Self.resultLimit) of \(found.count). Type more to narrow this down.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct AllContinueWatching: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List(app.continueWatching) { VideoRow(video: $0, showsFolder: true) }
            .navigationTitle("Continue Watching")
    }
}

struct FolderView: View {
    @Environment(AppModel.self) private var app
    var id: String

    var body: some View {
        if let folder = app.library.folder(id) {
            List(app.settings.sort.sorted(folder.items)) { ItemRow(item: $0) }
                .navigationTitle(folder.name)
                .toolbar { SortMenu() }
                .refreshable { await app.pullToRefresh() }
        } else {
            ContentUnavailableView("This folder is no longer in TorBox", systemImage: "folder")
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
            NavigationLink(value: folder.id) {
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
        Button { navigation.play(video) } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title).foregroundStyle(.primary)
                    Text(details(record, started: started)).font(.subheadline).foregroundStyle(.secondary)
                    if started, let record { ProgressLine(share: record.share).padding(.top, 2) }
                }
                Spacer(minLength: 0)
                if record?.watched == true {
                    Image(systemName: "checkmark").foregroundStyle(Color.amberLine).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .videoMenu(video)
    }

    private func details(_ record: PositionRecord?, started: Bool) -> String {
        var parts: [String] = []
        if record?.watched == true { parts.append("Watched") }
        if started, let record { parts.append(timeLeft(record.timeLeft)) }
        if showsFolder, video.folderName != video.title { parts.append(video.folderName) }
        parts.append(video.size.formatted(.byteCount(style: .file)))
        return parts.joined(separator: ", ")
    }
}

struct ContinueCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @ScaledMetric private var cardWidth = 236.0
    var video: Video

    var body: some View {
        Button { navigation.play(video) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(video.title).font(.headline).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "play.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.onAmber)
                        .frame(width: 36, height: 36)
                        .background(Color.amber, in: .circle)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 6)
                if let record = app.positions[video.id] {
                    Text(timeLeft(record.timeLeft)).font(.subheadline).foregroundStyle(.secondary)
                    ProgressLine(share: record.share)
                }
            }
            .padding(16)
            .frame(width: cardWidth)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .videoMenu(video)
    }
}

private extension View {
    func videoMenu(_ video: Video) -> some View { modifier(VideoMenu(video: video)) }
}

/// What touch and hold offers on a video.
private struct VideoMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var video: Video
    @State private var showsFileName = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                let record = app.positions[video.id]
                Button("Play from the beginning", systemImage: "backward.end") { navigation.play(video, from: 0) }
                if record?.watched == true {
                    Button("Mark as unwatched", systemImage: "circle") { app.mark(video, watched: false) }
                } else {
                    Button("Mark as watched", systemImage: "checkmark.circle") { app.mark(video, watched: true) }
                }
                if app.continueWatching.contains(video) {
                    Button("Remove from Continue Watching", systemImage: "minus.circle") { app.mark(video, watched: false) }
                }
                Button("Show original file name", systemImage: "doc") { showsFileName = true }
            }
            .alert("Original file name", isPresented: $showsFileName) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(video.fileName)
            }
    }
}
