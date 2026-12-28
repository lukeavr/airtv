import SwiftUI

/// Every file of a movie, a show or one episode.
struct FilesScreen: View {
    @Environment(AppModel.self) private var app
    var id: String
    var place: TitleCard.Place?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let card = TitleStore.shared.catalogue.card(id) {
                    PageTitle(text: card.name + (place.map { " S\($0.season) E\($0.episode)" } ?? "")).padding(.bottom, 20)
                    if let place {
                        lines(card, card.versions(season: place.season, episode: place.episode))
                    } else if card.seasons.isEmpty {
                        lines(card, sorted(card.entries))
                    } else {
                        ForEach(card.seasons, id: \.self) { season in
                            Text(season == 0 ? "Specials" : "Season \(season)").font(.system(size: 39, weight: .semibold)).padding(.top, 20)
                            lines(card, sorted(card.entries.filter { $0.season == season }))
                        }
                    }
                } else {
                    PageTitle(text: "This title is no longer in TorBox.")
                }
            }
            .padding(.bottom, Measure.rowRoom)
        }
        .scrollIndicators(.hidden)
        .pageLook()
    }

    private func sorted(_ entries: [TitleCard.Entry]) -> [Video] { entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) } }

    private func lines(_ card: TitleCard, _ videos: [Video]) -> some View {
        ForEach(videos) { video in
            let entry = TitleStore.shared.catalogue.entry(for: video.id)
            Button {
                // Another file of the same episode carries on from the same place.
                TVPlayback.shared.play(video, from: card.start(season: entry?.season, episode: entry?.episodes.first, app.positions))
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(video.fileName).font(.system(size: 32, weight: .semibold)).lineLimit(2)
                    Text([
                        app.positions[video.id]?.watched == true ? "Watched" : "", Title.quality(of: "\(video.fileName) \(video.path.first ?? "")"),
                        video.size.formatted(.byteCount(style: .file)),
                    ].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.system(size: 26)).opacity(0.75)
                }
            }
            .buttonStyle(LineButton())
            .contextMenu {
                Button("Play from the beginning", systemImage: "backward.end") { TVPlayback.shared.play(video, from: 0) }
                MarkButtons(card: card, range: entry?.place.map { .place($0) } ?? .all)
            }
        }
    }
}

/// The streams that the addons offer for a title or an episode, and the wait while a chosen one is added to TorBox.
struct StreamsScreen: View {
    var choice: StremioChoice
    /// Plays the video once it has been added to TorBox.
    var play: (Video) -> Void

    @State private var streams: [StremioStream] = []
    @State private var problems: [String] = []
    @State private var isLooking = true
    /// The stream being added, while it is being added or after it failed.
    @State private var adding: StremioStream?
    @State private var failure: String?
    /// The episode actually asked for, once a show's first episode has been found.
    @State private var place: TitleCard.Place?
    @State private var work: Task<Void, Never>?

    var body: some View {
        Group {
            if let adding { wait(adding) } else { list }
        }
        .task { await look() }
        .onDisappear { work?.cancel() }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                PageTitle(text: choice.name + (place.map { " S\($0.season) E\($0.episode)" } ?? "")).padding(.bottom, 20)
                if isLooking {
                    HStack(spacing: 20) {
                        ProgressView()
                        Text("Looking for streams…").font(.system(size: 32))
                    }
                    // Gives the remote's Back button something to work with.
                    .focusable()
                } else if streams.isEmpty {
                    Text(problems.isEmpty ? "The addons have nothing for this title." : problems.joined(separator: "\n")).font(.system(size: 32)).focusable()
                } else {
                    ForEach(problems, id: \.self) { Text($0).font(.system(size: 26)).foregroundStyle(Color.quiet) }
                    ForEach(streams) { stream in Button { choose(stream) } label: { line(stream) }.buttonStyle(LineButton()) }
                }
            }
            .padding(.bottom, Measure.rowRoom)
        }
        .scrollIndicators(.hidden)
    }

    private func line(_ stream: StremioStream) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 24) {
                Text(StremioStore.describe(stream)).font(.system(size: 32, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 0)
                if let seeders = stream.seeders { Text("👤 \(seeders)").accessibilityLabel("\(seeders) seeders") }
                if !stream.languages.isEmpty { Text(StremioRule.languageLine(stream.languages)).lineLimit(1) }
                if stream.subtitles { Image(systemName: "captions.bubble").accessibilityLabel("Subtitles") }
            }
            .font(.system(size: 28))
            Text([stream.size.map { $0.formatted(.byteCount(style: .file)) } ?? "", stream.quality, stream.addon].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                .font(.system(size: 26)).opacity(0.75)
        }
    }

    private func wait(_ stream: StremioStream) -> some View {
        VStack(spacing: 50) {
            if let failure {
                Text(failure).font(.system(size: 48, weight: .semibold)).multilineTextAlignment(.center)
                HStack(spacing: 30) {
                    Button("Try again") { choose(stream) }
                    Button("Back") { adding = nil }
                }
            } else {
                LoadingSymbol()
                Text("Adding to Torbox, please wait.").font(.system(size: 42, weight: .semibold))
                Button("Cancel") { cancel() }
            }
        }
        .buttonStyle(PillButton())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand { cancel() }
    }

    private func cancel() {
        work?.cancel()
        adding = nil
    }

    private func look() async {
        guard isLooking else { return }
        var wanted = choice.season.map { TitleCard.Place(season: $0, episode: choice.episode ?? 1) }
        // A show needs an episode. Without one, its first season and episode are used.
        if choice.title.kind == .show, wanted == nil, let details = await TitleStore.shared.details(choice.title),
           let first = details.seasons.map(\.number).sorted(by: { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }).first {
            wanted = .init(season: first, episode: await TitleStore.shared.episodes(choice.title, season: first).first?.number ?? 1)
        }
        guard !Task.isCancelled else { return }
        place = wanted
        let found = await StremioStore.shared.streams(of: choice.title, season: wanted?.season, episode: wanted?.episode)
        guard !Task.isCancelled else { return }
        (streams, problems, isLooking) = (StremioRule.sorted(found.streams), found.problems, false)
        // A next episode prefers the addon that the current one came from.
        if let provider = choice.provider, let match = streams.first(where: { $0.addon == provider }) { choose(match) }
    }

    private func choose(_ stream: StremioStream) {
        work?.cancel()
        (adding, failure) = (stream, nil)
        work = Task {
            do {
                let video = try await StremioStore.shared.addPlayable(stream, titleName: choice.name, id: choice.title, season: place?.season, episode: place?.episode)
                if !Task.isCancelled { play(video) }
            } catch {
                if !Task.isCancelled { failure = (error as? TorBoxError)?.localizedDescription ?? "The video could not be added." }
            }
        }
    }
}
