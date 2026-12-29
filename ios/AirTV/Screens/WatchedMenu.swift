import SwiftUI

/// Marks a movie, an episode, a season or a whole show, for the menus that open with touch and hold. It does not have to be in TorBox.
struct WatchedButtons: View {
    @Environment(AppModel.self) private var app
    var card: TitleCard
    var range: TitleCard.Range

    var body: some View {
        let titles = TitleStore.shared
        let marking = titles.marking(card, range)
        if marking.offersWatched {
            Button(card.markName(range, "watched"), systemImage: "checkmark.circle") { mark(range, true) }
        }
        if marking.offersUnwatched {
            Button(card.markName(range, "unwatched"), systemImage: "circle") { mark(range, false) }
        }
        if let end = marking.end, titles.marking(card, .upTo(end)).offersWatched {
            Button("Mark all up to here as watched", systemImage: "checkmark.circle.badge.plus") { mark(.upTo(end), true) }
        }
    }

    private func mark(_ range: TitleCard.Range, _ watched: Bool) {
        Task { if let notice = await TitleStore.shared.mark(card, range, watched: watched) { app.notice = notice } }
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

/// The menu of a library card: Play first, then Add to Library, TorBox, Stremio Addons and the watched marks.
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
            LibraryButton(card.summary)
            TorBoxButton(card: card, place: place)
            StremioAddonsButton(choice: StremioChoice.of(card, place: place)) { choice = $0 }
            WatchedButtons(card: card, range: .all)
        } else {
            LibraryButton(card.summary)
            StremioAddonsButton(choice: StremioChoice.of(card, place: place)) { choice = $0 }
            if card.canMark { WatchedButtons(card: card, range: .all) }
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
            .pickerPage((card?.name ?? "TorBox") + (place.map { " S\($0.season) E\($0.episode)" } ?? "")) { dismiss() }
        }
        .tint(.accentLine)
        .pickerSheet()
    }

    private func list(_ card: TitleCard) -> some View {
        List {
            if let place {
                files(card, card.versions(season: place.season, episode: place.episode))
            } else if card.seasons.isEmpty {
                files(card, sorted(card.entries))
            } else {
                ForEach(card.seasons, id: \.self) { season in
                    files(
                        card, sorted(card.entries.filter { $0.season == season }), in: season == 0 ? "Specials" : "Season \(season)",
                        isFirst: season == card.seasons.first
                    )
                }
            }
        }
        .cardList()
    }

    private func sorted(_ entries: [TitleCard.Entry]) -> [Video] { entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) } }

    @ViewBuilder private func files(_ card: TitleCard, _ videos: [Video], in season: String? = nil, isFirst: Bool = true) -> some View {
        PickerTop(isFirst: isFirst) {
            Text([season, videos.count == 1 ? "1 file" : "\(videos.count) files"].compactMap { $0 }.joined(separator: ", "))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.onBackground)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, FilterRoom.listMargin + 16)
        }
        Section { ForEach(videos) { FileRow(card: card, video: $0, play: play) }.cardRows() }
            .listSectionMargins(.vertical, 8)
            .listSectionMargins(.horizontal, FilterRoom.listMargin)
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
            play(video, card.isCollection ? TitleStore.shared.start(of: video) : card.start(of: video.id, season: entry?.season, episode: entry?.episodes.first, app.positions))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(video.fileName).font(.headline).lineLimit(3)
                if !quality.isEmpty { Text(quality).font(.footnote).foregroundStyle(Color.accentLine) }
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
