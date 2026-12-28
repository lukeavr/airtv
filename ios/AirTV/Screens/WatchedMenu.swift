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
}

/// Opens the list of a title's files. For a show, the files start at the episode that was watched last or comes next.
struct TorBoxButton: View {
    @Environment(Navigation.self) private var navigation
    var card: TitleCard?
    var place: TitleCard.Place?

    var body: some View {
        if let card, !card.entries.isEmpty {
            Button("TorBox", systemImage: "shippingbox") { navigation.path.append(.files(card.id, place)) }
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
                          preferProvider: choice?.provider) { video in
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

/// Every file of a movie, a show or one episode, as it is named in TorBox.
struct FilesView: View {
    var id: String
    var place: TitleCard.Place?

    var body: some View {
        if let card = TitleStore.shared.catalogue.card(id) {
            List {
                if let place {
                    Section("Season \(place.season), episode \(place.episode)") { files(card, card.versions(season: place.season, episode: place.episode)) }
                } else if card.seasons.isEmpty {
                    files(card, sorted(card.entries))
                } else {
                    ForEach(card.seasons, id: \.self) { season in
                        Section(season == 0 ? "Specials" : "Season \(season)") { files(card, sorted(card.entries.filter { $0.season == season })) }
                    }
                }
            }
            .navigationTitle(card.name)
            .navigationBarTitleDisplayMode(.inline)
            .searchesPlace()
        } else {
            ContentUnavailableView("This title is no longer in TorBox", systemImage: "film")
        }
    }

    private func sorted(_ entries: [TitleCard.Entry]) -> [Video] { entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) } }

    private func files(_ card: TitleCard, _ videos: [Video]) -> some View {
        ForEach(videos) { FileRow(card: card, video: $0) }
    }
}

private struct FileRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    var card: TitleCard
    var video: Video

    var body: some View {
        let entry = TitleStore.shared.catalogue.entry(for: video.id)
        Button {
            // Another file of the same episode carries on from the same place.
            navigation.play(card, video, season: entry?.season, episode: entry?.episodes.first)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.fileName).foregroundStyle(.primary)
                    Text(video.detail).font(.subheadline).foregroundStyle(.secondary)
                    Text(video.path.joined(separator: " / ")).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if app.positions[video.id]?.watched == true { Image(systemName: "checkmark").foregroundStyle(Color.amberLine).accessibilityLabel("Watched") }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .videoMenu(video)
    }
}
