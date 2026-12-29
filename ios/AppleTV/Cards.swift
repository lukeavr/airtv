import SwiftUI

/// Stands in for a poster or a picture.
struct NameTile: View {
    var name: String
    var body: some View { Text(name).font(.system(size: 30, weight: .semibold)).multilineTextAlignment(.center).lineLimit(5).padding(18) }
}

/// The two lines below a picture.
struct CardWords: View {
    var name: String
    var detail: String
    var lines = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 28, weight: .semibold)).lineLimit(lines)
            if !detail.isEmpty { Text(detail).font(.system(size: 26)).foregroundStyle(Color.quiet).lineLimit(1) }
        }
        .multilineTextAlignment(.leading)
        .padding(.top, 16)
    }
}

/// A movie, a show or a folder of the library.
struct PosterCard: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var card: TitleCard

    var body: some View {
        Button { navigation.open(.title(card.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                CardPicture(
                    url: card.summary?.poster.flatMap { MovieDatabase.picture($0, .poster) }, size: Measure.poster,
                    isWatched: TitleStore.shared.isDone(card), share: share
                ) { NameTile(name: card.name) }
                CardWords(name: card.name, detail: detail)
            }
            .frame(width: Measure.poster.width, alignment: .leading)
        }
        .buttonStyle(CardButton())
        .cardMenu(card)
        .accessibilityElement(children: .combine)
    }

    private var share: Double? {
        guard card.kind == .movie, !card.isCollection, let record = card.record(app.positions), !record.watched, record.position >= 1 else { return nil }
        return record.share
    }

    private var detail: String {
        if card.isCollection { return card.entries.count == 1 ? "1 video" : "\(card.entries.count) videos" }
        return card.year.map(String.init) ?? (card.kind == .show ? "TV show" : "Movie")
    }
}

/// A title that Explore found, whether or not it is in TorBox.
struct ExploreCard: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var title: TitleSummary

    var body: some View {
        let catalogue = TitleStore.shared.catalogue
        let card = catalogue.card(title.id.description) ?? catalogue.cards.first { $0.summary?.id == title.id }
            ?? TitleCard(id: title.id.description, kind: title.id.kind, name: title.name, year: title.year, summary: title)
        let isInTorBox = !card.entries.isEmpty
        let isWatched = TitleStore.shared.isDone(card)
        Button { navigation.open(.title(card.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                CardPicture(url: title.poster.flatMap { MovieDatabase.picture($0, .poster) }, size: Measure.poster, isWatched: isWatched) {
                    NameTile(name: title.name)
                } over: {
                    if isInTorBox, !isWatched {
                        Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(Color.onAccent, Color.accentFill)
                            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).accessibilityHidden(true)
                    }
                }
                CardWords(name: title.name, detail: [title.year.map(String.init), isInTorBox ? "In TorBox" : nil].compactMap { $0 }.joined(separator: ", "))
            }
            .frame(width: Measure.poster.width, alignment: .leading)
        }
        .buttonStyle(CardButton())
        .cardMenu(card)
        .accessibilityElement(children: .combine)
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

private struct ContinueCard: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var video: Video
    /// The next episode of a show, rather than a video that was started.
    var isNext: Bool

    var body: some View {
        let card = TitleStore.shared.card(of: video)
        let place = TitleStore.shared.place(of: video)
        let choice = video.id.kind == .link ? StremioChoice.of(video, name: card?.name ?? video.folderName) : .of(card, place: place)
        let canOpen = StremioStore.shared.canOpen(video)
        let record = app.positions[video.id]
        let name = card?.name ?? video.title
        let number = place.map { "S\($0.season) E\($0.episode)" }
        let left = isNext ? "Next episode" : record.map { timeLeft($0.timeLeft) }
        Button {
            // A title that played through an addon on another device is looked up with the addons here.
            if let choice, !canOpen, StremioStore.shared.isReady { navigation.open(.streams(choice)) } else { TVPlayback.shared.play(video) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                CardPicture(url: card?.summary?.backdrop.flatMap { MovieDatabase.picture($0, .wide) }, size: Measure.still, share: isNext ? nil : record?.share) {
                    NameTile(name: name)
                }
                CardWords(name: name, detail: [number, left].compactMap { $0 }.joined(separator: ", "), lines: 1)
            }
            .frame(width: Measure.still.width, alignment: .leading)
        }
        .buttonStyle(CardButton())
        .contextMenu {
            if canOpen { Button("Play from the beginning", systemImage: "backward.end") { TVPlayback.shared.play(video, from: 0) } }
            LibraryButton(card?.summary)
            if let card {
                if card.kind == .show { Button("Go to show", systemImage: "tv") { navigation.open(.title(card.id)) } }
                FilesButton(card: card, place: place)
                AddonsButton(choice: choice)
                if video.id.kind != .link {
                    MarkButtons(card: card, range: place.map { .place($0) } ?? .all)
                } else {
                    Button("Mark as watched", systemImage: "checkmark.circle") { app.mark(video, watched: true) }
                }
            }
            Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
        }
        // Its picture comes from The Movie Database, because the library does not have it.
        .task(id: video.id) { if let id = video.id.linkedTitle { await TitleStore.shared.learn(id) } }
        .accessibilityElement(children: .combine)
    }
}

/// The next episode of a show, when the library does not have it. It is found in the same way as by the player's Next episode button.
private struct NextEpisodeCard: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var next: UpNextEpisode

    var body: some View {
        let card = TitleStore.shared.catalogue.cards.first { !$0.isCollection && $0.summary?.id == next.title }
        let name = card?.name ?? next.name
        let release = next.release.flatMap { $0.isOut(Date.now.timeIntervalSince1970 * 1000) ? nil : $0 }
        Button {
            if release != nil {
                open(card)
            } else if StremioStore.shared.isReady {
                navigation.open(.streams(.init(
                    title: next.title, name: name, season: next.season, episode: next.episode, provider: StremioStore.shared.provider(for: next.title)
                )))
            } else {
                navigation.say("The next episode is not in your library, and no Stremio addons are set up.")
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                CardPicture(url: (card?.summary?.backdrop ?? next.backdrop).flatMap { MovieDatabase.picture($0, .wide) }, size: Measure.still) {
                    NameTile(name: name)
                }
                CardWords(name: name, detail: "S\(next.season) E\(next.episode), \(release?.text() ?? "Next episode, not in TorBox")", lines: 1)
            }
            .frame(width: Measure.still.width, alignment: .leading)
        }
        .buttonStyle(CardButton())
        .contextMenu {
            LibraryButton(id: next.title, card?.summary)
            Button("Go to show", systemImage: "tv") { open(card) }
            AddonsButton(choice: .init(title: next.title, name: name, season: next.season, episode: next.episode))
            MarkButtons(card: card ?? TitleCard(next), range: .place(.init(season: next.season, episode: next.episode)))
            Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(next) }
        }
        .accessibilityElement(children: .combine)
    }

    private func open(_ card: TitleCard?) {
        Task {
            if card == nil { await TitleStore.shared.learn(next.title) }
            navigation.open(.title(card?.id ?? next.title.description))
        }
    }
}

// MARK: What holding the remote's middle button offers

extension View {
    /// The menu of a poster. A title that is not in TorBox offers Add to Library, the addons and the watched marks.
    @ViewBuilder
    func cardMenu(_ card: TitleCard) -> some View {
        if !card.entries.isEmpty || card.summary != nil { contextMenu { CardMenu(card: card) } } else { self }
    }
}

private struct CardMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var card: TitleCard

    var body: some View {
        let place = card.menuPlace(app.positions)
        if !card.entries.isEmpty, !card.isCollection {
            Button("Play" + (place.map { " S\($0.season) E\($0.episode)" } ?? ""), systemImage: "play") {
                navigation.play(card, season: place?.season, episode: place?.episode)
            }
        }
        LibraryButton(card.summary)
        FilesButton(card: card, place: place)
        AddonsButton(choice: .of(card, place: place))
        if card.canMark { MarkButtons(card: card, range: .all) }
    }
}

struct FilesButton: View {
    @Environment(TVNavigation.self) private var navigation
    var card: TitleCard
    var place: TitleCard.Place?

    var body: some View {
        if !card.entries.isEmpty { Button("TorBox", systemImage: "shippingbox") { navigation.open(.files(card.id, place)) } }
    }
}

struct AddonsButton: View {
    @Environment(TVNavigation.self) private var navigation
    var choice: StremioChoice?

    var body: some View {
        if let choice, StremioStore.shared.isReady { Button("Stremio Addons", systemImage: "sparkles") { navigation.open(.streams(choice)) } }
    }
}

struct MarkButtons: View {
    @Environment(TVNavigation.self) private var navigation
    var card: TitleCard
    var range: TitleCard.Range

    var body: some View {
        let titles = TitleStore.shared
        let marking = titles.marking(card, range)
        if marking.offersWatched { Button(card.markName(range, "watched"), systemImage: "checkmark.circle") { mark(range, true) } }
        if marking.offersUnwatched { Button(card.markName(range, "unwatched"), systemImage: "circle") { mark(range, false) } }
        if let end = marking.end, titles.marking(card, .upTo(end)).offersWatched {
            Button("Mark all up to here as watched", systemImage: "checkmark.circle.badge.plus") { mark(.upTo(end), true) }
        }
    }

    private func mark(_ range: TitleCard.Range, _ watched: Bool) {
        Task { if let notice = await TitleStore.shared.mark(card, range, watched: watched) { navigation.say(notice) } }
    }
}
