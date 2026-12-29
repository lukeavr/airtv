import SwiftUI

/// Every title as a poster.
struct CardGrid: View {
    var cards: [TitleCard]
    @ScaledMetric private var width = 150.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: 20, alignment: .top)], spacing: 24) {
            ForEach(cards) { PosterCard(card: $0) }
        }
    }
}

struct PosterCard: View {
    @Environment(AppModel.self) private var app
    var card: TitleCard

    var body: some View {
        NavigationLink(value: card.route) {
            VStack(alignment: .leading, spacing: 8) {
                Picture(url: card.summary?.poster.flatMap { MovieDatabase.picture($0, .poster) }) { NameTile(card: card) }
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .watchedMark(TitleStore.shared.isDone(card))
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(alignment: .bottom) {
                        if card.kind == .movie, let record = card.record(app.positions), !record.watched, record.position >= 1 {
                            ProgressLine(share: record.share).padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    Text(detail).font(.footnote).foregroundStyle(Color.onBackground).lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(CardMenu(card: card))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if card.isCollection { return card.entries.count == 1 ? "1 video" : "\(card.entries.count) videos" }
        let year = card.year.map(String.init)
        guard card.kind == .show else { return year ?? "Movie" }
        let count = card.seasons.count
        return [year, count == 1 ? "1 season" : "\(count) seasons"].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Stands in for a poster.
private struct NameTile: View {
    var card: TitleCard

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: card.isCollection ? "folder" : card.kind == .show ? "tv" : "film").font(.title).foregroundStyle(.secondary)
            Text(card.name).font(.headline).multilineTextAlignment(.center).lineLimit(5)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary)
    }
}

/// Touch and hold on a poster. Search results and library cards offer Change this title; Explore cards do not.
struct CardMenu: ViewModifier {
    var card: TitleCard
    var showsMatch = true
    @State private var choice: StremioChoice?

    /// A title that The Movie Database knows can always be added to the local library.
    private var hasSomething: Bool { showsMatch || !card.entries.isEmpty || card.summary != nil }

    func body(content: Content) -> some View {
        if hasSomething {
            content
                .contextMenu {
                    LibraryCardMenu(card: card, choice: $choice)
                    if showsMatch, !card.entries.isEmpty { MatchButton(card: card) }
                }
                .stremioChoice($choice)
        } else {
            content
        }
    }
}

/// Opens the search for the right title.
struct MatchButton: View {
    @Environment(Navigation.self) private var navigation
    var card: TitleCard

    var body: some View {
        if !TitleStore.shared.key.isEmpty {
            Button(card.summary == nil ? "Find this title" : "Change this title", systemImage: "magnifyingglass") { navigation.matching = card }
        }
    }
}

extension TitleCard {
    /// The page that a card opens.
    var route: Route { folder.map(Route.folder) ?? (isCollection ? .collection(id) : .title(id)) }
}

/// One button for each file of a movie or an episode. The one that plays by default has a tick.
struct VersionButtons: View {
    @Environment(Navigation.self) private var navigation
    @Environment(AppModel.self) private var app
    private let card: TitleCard?
    private let season: Int?
    private let episode: Int?
    private var usual: Video?
    private var choose: ((Video) -> Void)?

    init(card: TitleCard, season: Int?, episode: Int?) { (self.card, self.season, self.episode) = (card, season, episode) }

    /// For a play button that belongs to one file.
    init(video: Video, choose: ((Video) -> Void)? = nil) {
        let titles = TitleStore.shared.catalogue
        let (card, entry) = (titles.card(for: video.id), titles.entry(for: video.id))
        self.init(card: card?.isCollection == false ? card : nil, season: entry?.season, episode: entry?.episodes.first, usual: video, choose: choose)
    }

    private init(card: TitleCard?, season: Int?, episode: Int?, usual: Video, choose: ((Video) -> Void)?) {
        (self.card, self.season, self.episode, self.usual, self.choose) = (card, season, episode, usual, choose)
    }

    var body: some View {
        if let card {
            let usual = usual ?? card.version(season: season, episode: episode, app.positions)
            Section(season.map { "Play S\($0) E\(episode ?? 1)" } ?? "Play") {
                ForEach(card.versions(season: season, episode: episode)) { video in
                    Button {
                        if let choose { choose(video) } else { navigation.play(card, video, season: season, episode: episode) }
                    } label: {
                        if video == usual { Image(systemName: "checkmark") }
                        Text(video.detail)
                        Text(video.fileName)
                    }
                }
            }
        }
    }

    static func hasChoice(_ video: Video) -> Bool {
        let titles = TitleStore.shared.catalogue
        guard let card = titles.card(for: video.id), !card.isCollection, let entry = titles.entry(for: video.id) else { return false }
        return card.versions(season: entry.season, episode: entry.episodes.first).count > 1
    }
}

/// One card of Continue Watching.
struct ShelfCard: View {
    var item: ShelfItem

    var body: some View {
        switch item {
        case .video(let video, let isNext): ContinueCard(video: video, isNext: isNext)
        case .missing(let next): NextEpisodeCard(next: next)
        }
    }
}

/// The next episode of a show, when the library does not have it. It is found in the same way as by the player's Next episode button.
private struct NextEpisodeCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var next: UpNextEpisode
    @State private var choice: StremioChoice?
    @State private var showsProblem = false

    var body: some View {
        let titles = TitleStore.shared
        let card = titles.catalogue.cards.first { !$0.isCollection && $0.summary?.id == next.title }
        let name = card?.name ?? next.name
        let release = next.release.flatMap { $0.isOut(Date.now.timeIntervalSince1970 * 1000) ? nil : $0 }
        Button {
            if release != nil { open(card) } else if StremioStore.shared.isReady { choice = streams(name) } else { showsProblem = true }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Picture(url: (card?.summary?.backdrop ?? next.backdrop).flatMap { MovieDatabase.picture($0, .wide) }) {
                    Image(systemName: "play.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let release {
                        ShelfLine(isPlayable: false) { Text(release.text()).lineLimit(1).minimumScaleFactor(0.7) }
                    } else {
                        ShelfLine { Text("Next episode") }
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text("S\(next.season) E\(next.episode)\(release == nil ? ", not in TorBox" : "")").font(.footnote).foregroundStyle(Color.onBackground)
                }
            }
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .contextMenu {
            LibraryButton(id: next.title, card?.summary)
            Button("Go to show", systemImage: "tv") { open(card) }
            StremioAddonsButton(choice: StremioChoice(title: next.title, name: name, season: next.season, episode: next.episode)) { choice = $0 }
            WatchedButtons(card: card ?? TitleCard(next), range: .place(.init(season: next.season, episode: next.episode)))
            Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(next) }
        }
        .stremioChoice($choice)
        .alert("Next episode", isPresented: $showsProblem) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The next episode is not in your library, and no Stremio addons are set up.")
        }
        .accessibilityElement(children: .combine)
    }

    private func open(_ card: TitleCard?) {
        Task {
            if card == nil { await TitleStore.shared.learn(next.title) }
            navigation.path.append(.title(card?.id ?? next.title.description))
        }
    }

    private func streams(_ name: String) -> StremioChoice {
        StremioChoice(title: next.title, name: name, season: next.season, episode: next.episode, provider: StremioStore.shared.provider(for: next.title))
    }
}

/// The line over the bottom of a picture in Continue Watching.
private struct ShelfLine<Content: View>: View {
    var isPlayable = true
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            if isPlayable { Image(systemName: "play.fill") }
            content
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.white)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.linearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
    }
}

/// Something to continue, with its picture.
private struct ContinueCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var video: Video
    /// The next episode of a show, rather than a video that was started.
    var isNext: Bool
    @State private var choice: StremioChoice?

    var body: some View {
        let titles = TitleStore.shared
        let card = titles.card(of: video)
        let place = titles.place(of: video)
        let name = card?.name ?? video.title
        Button {
            // A title that played through an addon on another device is looked up with the addons here.
            if StremioStore.shared.canOpen(video) || !StremioStore.shared.isReady { navigation.play(video) } else { choice = .of(video, name: name) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Picture(url: card?.summary?.backdrop.flatMap { MovieDatabase.picture($0, .wide) }) {
                    Image(systemName: "play.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if isNext {
                        ShelfLine { Text("Next episode") }
                    } else if let record = app.positions[video.id] {
                        ShelfLine {
                            ProgressLine(share: record.share)
                            Text(timeLeft(record.timeLeft))
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(place.map { "S\($0.season) E\($0.episode)" } ?? card?.year.map(String.init) ?? " ")
                        .font(.footnote).foregroundStyle(Color.onBackground)
                }
            }
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .videoMenu(video, continuing: true)
        .stremioChoice($choice)
        // Its picture comes from The Movie Database, because the library does not have it.
        .task(id: video.id) { if let id = video.id.linkedTitle { await TitleStore.shared.learn(id) } }
        .accessibilityElement(children: .combine)
    }
}

/// A title among search results.
struct CardRow: View {
    var card: TitleCard

    var body: some View {
        NavigationLink(value: card.route) {
            HStack(spacing: 14) {
                Picture(url: card.summary?.poster.flatMap { MovieDatabase.picture($0, .person) }) {
                    Image(systemName: card.kind == .show ? "tv" : "film").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
                .frame(width: 44, height: 66)
                .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.name)
                    Text([card.isCollection ? "Videos" : card.kind == .show ? "TV show" : "Movie", card.year.map(String.init)].compactMap { $0 }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .modifier(CardMenu(card: card))
    }
}
