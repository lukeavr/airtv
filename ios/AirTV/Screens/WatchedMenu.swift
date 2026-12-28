import SwiftUI

/// Marks a movie, an episode, a season or a whole show, for the menus that open with touch and hold.
struct WatchedButtons: View {
    @Environment(AppModel.self) private var app
    var card: TitleCard
    var range: TitleCard.Range

    var body: some View {
        let isWatched = card.isWatched(range, app.positions)
        if !isWatched {
            Button(name("watched"), systemImage: "checkmark.circle") { mark(range, true) }
        }
        if isWatched || card.hasStarted(range, app.positions) {
            Button(name("unwatched"), systemImage: "circle") { mark(range, false) }
        }
        if let end = card.end(of: range), !card.isWatched(.upTo(end), app.positions) {
            Button("Mark all up to here as watched", systemImage: "checkmark.circle.badge.plus") { mark(.upTo(end), true) }
        }
    }

    private func name(_ state: String) -> String {
        switch range {
        case .season(let season): "Mark \(season == 0 ? "specials" : "season \(season)") as \(state)"
        case .all: card.isCollection ? "Mark all as \(state)" : card.kind == .show ? "Mark show as \(state)" : "Mark as \(state)"
        case .place, .upTo: "Mark as \(state)"
        }
    }

    private func mark(_ range: TitleCard.Range, _ watched: Bool) { app.mark(card.files(toMark: range, watched: watched, app.positions), watched: watched) }
}

/// Where the TorBox file list and the addon streams start for a card: a show's current or next episode, or nothing for a movie or a folder.
extension TitleCard {
    func menuPlace(_ positions: Positions) -> Place? {
        kind == .show && !isCollection ? current(positions) : nil
    }

    /// Where a movie or an episode carries on, whichever of its files was used before.
    func start(season: Int?, episode: Int?, _ positions: Positions) -> Double {
        record(season: season, episode: episode, positions).map { $0.watched ? 0 : $0.position } ?? 0
    }
}

/// Opens the list of a title's files. For a show, the files start at the episode that was watched last or comes next.
struct TorBoxButton: View {
    @Environment(Navigation.self) private var navigation
    var card: TitleCard?
    var place: TitleCard.Place?

    var body: some View {
        if let card, !card.entries.isEmpty {
            Button("TorBox", systemImage: "shippingbox") { navigation.files = FilesChoice(card: card.id, place: place) }
        }
    }
}

/// What the Stremio Addons option opens: the addons' streams for a title or one of its episodes.
struct StremioChoice: Equatable {
    var title: TitleID
    var name: String
    var season: Int?
    var episode: Int?
    /// The addon whose stream is taken at once, when it has one.
    var provider: String? = nil

    /// The current episode of a show in the library. Without one, the addons pick the show's first episode.
    static func of(_ card: TitleCard?, place: TitleCard.Place?) -> StremioChoice? {
        guard let card, let id = card.summary?.id else { return nil }
        return StremioChoice(title: id, name: card.name, season: place?.season, episode: place?.episode)
    }
}

/// Opens the addons' stream list for a title or an episode, when Stremio addons have been added.
struct StremioAddonsButton: View {
    var choice: StremioChoice?
    var choose: (StremioChoice) -> Void

    var body: some View {
        if let choice, StremioStore.shared.isReady {
            Button("Stremio Addons", systemImage: "sparkles") { choose(choice) }
        }
    }
}

/// The stream list a menu choice opens. The sheet is on the screen, not in the context menu, so that it can open once the menu closes.
private struct StremioChoiceSheet: ViewModifier {
    @Binding var choice: StremioChoice?
    @Environment(Navigation.self) private var navigation

    func body(content: Content) -> some View {
        content
            .stremioSheet(isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                          id: choice?.title, name: choice?.name ?? "", season: choice?.season, episode: choice?.episode,
                          preferProvider: choice?.provider, isDark: navigation.isDarkened) { video in
                choice = nil
                navigation.play(video)
            }
    }
}

extension View {
    /// Presents the addons' stream list for the title or episode chosen from a menu.
    func stremioChoice(_ choice: Binding<StremioChoice?>) -> some View { modifier(StremioChoiceSheet(choice: choice)) }
}

/// The menu of a library card: Play first, then TorBox, Stremio Addons and the watched marks.
/// Explore cards use the same list for the titles they have in TorBox, without Change this title.
struct LibraryCardMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var card: TitleCard
    @Binding var choice: StremioChoice?

    init(card: TitleCard, choice: Binding<StremioChoice?>) {
        self.card = card
        _choice = choice
    }

    var body: some View {
        let place = card.menuPlace(app.positions)
        if !card.entries.isEmpty {
            if !card.isCollection {
                if let video = card.version(season: place?.season, episode: place?.episode, app.positions) {
                    Button("Play" + (place.map { " S\($0.season) E\($0.episode)" } ?? ""), systemImage: "play") {
                        navigation.play(card, video, season: place?.season, episode: place?.episode)
                    }
                }
            }
            TorBoxButton(card: card, place: place)
            StremioAddonsButton(choice: StremioChoice.of(card, place: place)) { choice = $0 }
            WatchedButtons(card: card, range: .all)
        } else {
            StremioAddonsButton(choice: StremioChoice.of(card, place: place)) { choice = $0 }
        }
    }
}

/// What the TorBox option opens: every file of a movie, a show or one episode, in the same look as the addons' streams.
struct FilesView: View {
    @Environment(\.dismiss) private var dismiss
    var id: String
    var place: TitleCard.Place?
    /// Plays a file from a position. The presenter closes this sheet first.
    var play: (Video, Double) -> Void

    var body: some View {
        let card = TitleStore.shared.catalogue.card(id)
        NavigationStack {
            Group {
                if let card {
                    list(card)
                } else {
                    ContentUnavailableView("This title is no longer in TorBox", systemImage: "film")
                }
            }
            .listSheetStyle()
            .navigationTitle((card?.name ?? "TorBox") + (place.map { " S\($0.season) E\($0.episode)" } ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .tint(.amberLine)
    }

    private func list(_ card: TitleCard) -> some View {
        List {
            if let place {
                files(card, card.versions(season: place.season, episode: place.episode))
            } else if card.seasons.isEmpty {
                files(card, sorted(card.entries))
            } else {
                ForEach(card.seasons, id: \.self) { season in
                    files(card, sorted(card.entries.filter { $0.season == season }), in: season == 0 ? "Specials" : "Season \(season)")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func sorted(_ entries: [TitleCard.Entry]) -> [Video] { entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) } }

    private func files(_ card: TitleCard, _ videos: [Video], in season: String? = nil) -> some View {
        Section {
            ForEach(videos) { FileRow(card: card, video: $0, play: play) }
        } header: {
            Text([season, videos.count == 1 ? "1 file" : "\(videos.count) files"].compactMap { $0 }.joined(separator: ", "))
        }
    }
}

private struct FileRow: View {
    @Environment(AppModel.self) private var app
    var card: TitleCard
    var video: Video
    var play: (Video, Double) -> Void

    var body: some View {
        let entry = TitleStore.shared.catalogue.entry(for: video.id)
        let quality = Title.quality(of: "\(video.fileName) \(video.path.first ?? "")")
        let isWatched = app.positions[video.id]?.watched == true
        Button {
            // Another file of the same episode carries on from the same place. The videos of a folder each have their own.
            play(video, card.isCollection ? app.positions.start(of: video.id) : card.start(season: entry?.season, episode: entry?.episodes.first, app.positions))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(video.fileName).font(.headline).lineLimit(3)
                if !quality.isEmpty { Text(quality).font(.footnote).foregroundStyle(Color.amberLine) }
                HStack(spacing: 12) {
                    if isWatched { Label("Watched", systemImage: "checkmark") }
                    Text(video.size.formatted(.byteCount(style: .file)))
                    if !video.path.isEmpty { Text(video.path.joined(separator: " / ")).lineLimit(1).truncationMode(.middle) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Play from the beginning", systemImage: "backward.end") { play(video, 0) }
            if !card.isCollection {
                WatchedButtons(card: card, range: entry?.place.map { .place($0) } ?? .all)
            } else {
                Button(isWatched ? "Mark as unwatched" : "Mark as watched", systemImage: isWatched ? "circle" : "checkmark.circle") {
                    app.mark(video, watched: !isWatched)
                }
            }
        }
    }
}
