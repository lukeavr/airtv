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

/// Opens the list of a title's files.
struct FilesButton: View {
    @Environment(Navigation.self) private var navigation
    var card: TitleCard
    var place: TitleCard.Place?

    var body: some View {
        Button("Browse TorBox files", systemImage: "folder") { navigation.path.append(.files(card.id, place)) }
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
