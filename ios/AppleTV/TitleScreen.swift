import SwiftUI

/// A movie, a show or a folder: a large picture, what it is about, and its episodes or files.
struct TitleScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var id: String

    @State private var details: TitleDetails?
    @State private var season: Int?
    @State private var episodes: [Int: [EpisodeDetails]] = [:]
    @State private var specialLength = SpecialLength.any
    @State private var frosted: UIImage?
    private let titles = TitleStore.shared

    var body: some View {
        if let card = titles.card(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 42) {
                    top(card)
                    if card.isCollection { files(card) } else if card.kind == .show { shows(card) }
                }
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { background(card) }
            .task(id: id) {
                season = season ?? card.current(app.positions)?.season ?? card.seasons.first
                if let title = card.summary?.id { details = await titles.details(title) }
                season = season ?? seasonNumbers(card).first
                await titles.prepareMarks(card)
            }
            .task(id: card.summary?.backdrop) {
                guard let url = card.summary?.backdrop.flatMap({ MovieDatabase.picture($0, .wide) }) else { return }
                frosted = await Pictures.frosted(url)
            }
            .onChange(of: card.current(app.positions)) { _, place in
                // The next episode after watching one can be in another season.
                if let place { season = place.season }
            }
            .task(id: season) {
                guard let season, episodes[season] == nil, let title = card.summary?.id else { return }
                episodes[season] = await titles.episodes(title, season: season)
            }
        } else {
            VStack(alignment: .leading, spacing: 40) {
                Text("This title is no longer in TorBox.").font(.system(size: 60, weight: .bold))
                Button("Back") { _ = navigation.path.popLast() }.buttonStyle(PillButton())
            }
            .pageLook()
        }
    }

    // MARK: The picture

    /// The title's picture fades into its own frosted copy, or into the plain background.
    private func background(_ card: TitleCard) -> some View {
        ZStack {
            Wallpaper()
            if Appearance.shared.showsArt, let frosted { Image(uiImage: frosted).resizable().scaledToFill().frame(width: 1920, height: 1080).clipped().transition(.opacity) }
            if let backdrop = card.summary?.backdrop {
                Picture(url: MovieDatabase.picture(backdrop, .full)) { Color.clear }
                    .frame(width: 1920, height: 1080)
                    .overlay { LinearGradient(colors: [Color.base.opacity(0.8), .clear], startPoint: .leading, endPoint: .init(x: 0.7, y: 0.5)) }
                    .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: Color.base.opacity(0.5), location: 0.8)], startPoint: .top, endPoint: .bottom) }
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 0.96)], startPoint: .top, endPoint: .bottom) }
            }
        }
        .frame(width: 1920, height: 1080)
        .animation(.easeOut(duration: 0.3), value: frosted == nil)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: What it is about

    private func top(_ card: TitleCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            Text(card.name).font(.system(size: 78, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
            Text(facts(card).joined(separator: "  ·  ")).font(.system(size: 32)).foregroundStyle(Color(white: 0.88))
            if !card.isCollection { buttons(card).padding(.vertical, 14) }
            // A title of the local library is saved without its description.
            if let overview = [card.summary?.overview, details?.summary.overview].compactMap({ $0 }).first(where: { !$0.isEmpty }) { Text(overview).font(.system(size: 32)).lineSpacing(4).lineLimit(3) }
            if let cast = details?.cast, !cast.isEmpty {
                Text("With \(cast.prefix(5).map(\.name).joined(separator: ", "))").font(.system(size: 28)).foregroundStyle(Color.quiet).lineLimit(1)
            }
        }
        .frame(maxWidth: 1500, minHeight: card.isCollection ? 160 : card.kind == .movie ? 860 : 640, alignment: .bottomLeading)
        .shadow(color: .black.opacity(card.isCollection ? 0 : 0.35), radius: 8)
        .focusSection()
    }

    private func facts(_ card: TitleCard) -> [String] {
        if card.isCollection { return [card.entries.count == 1 ? "1 video" : "\(card.entries.count) videos"] }
        var facts = [card.year.map(String.init), details?.certificate].compactMap { $0 }
        if card.kind == .show {
            let count = seasonNumbers(card).filter { $0 != 0 }.count
            if count > 0 { facts.append(count == 1 ? "1 season" : "\(count) seasons") }
        } else if let minutes = details?.minutes, minutes > 0 {
            facts.append(length(minutes))
        }
        if let rating = card.summary?.rating { facts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))") }
        return facts + (details?.summary.genres ?? card.summary?.genres ?? []).prefix(3)
    }

    private func buttons(_ card: TitleCard) -> some View {
        let place = card.current(app.positions)
        let record = card.record(season: place?.season, episode: place?.episode, app.positions)
        let hasStarted = record.map { !$0.watched && $0.position >= 1 } ?? false
        let video = card.version(season: place?.season, episode: place?.episode, app.positions)
        // A show that is not in TorBox has no place yet, so the season on the screen and its first episode are used.
        let addonSeason = card.kind == .show ? season : nil
        let addonEpisode = addonSeason.flatMap { episodeNumbers(card, $0).first }
        return HStack(spacing: 30) {
            if let video {
                Button { navigation.play(card, season: place?.season, episode: place?.episode) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "play.fill")
                        VStack(alignment: .leading, spacing: 0) {
                            Text((hasStarted ? "Resume" : "Play") + (place.map { " S\($0.season) E\($0.episode)" } ?? ""))
                            if hasStarted, let record { Text(timeLeft(record.timeLeft)).font(.system(size: 24)) }
                        }
                    }
                }
                .contextMenu {
                    LibraryButton(card.summary)
                    FilesButton(card: card, place: card.menuPlace(app.positions))
                    AddonsButton(choice: .of(card, place: card.menuPlace(app.positions)))
                    Button("Play from the beginning", systemImage: "backward.end") { TVPlayback.shared.play(video, from: 0) }
                    MarkButtons(card: card, range: place.map { .place($0) } ?? .all)
                    if app.isContinuing(video) {
                        Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
                    }
                }
                if hasStarted { Button("From the beginning", systemImage: "backward.end.fill") { TVPlayback.shared.play(video, from: 0) } }
                Button("Choose a file", systemImage: "shippingbox") { navigation.open(.files(card.id, card.menuPlace(app.positions))) }
            } else if let title = card.summary?.id, StremioStore.shared.isReady {
                Button("Play", systemImage: "play.fill") {
                    navigation.open(.streams(.init(title: title, name: card.name, season: addonSeason, episode: addonEpisode)))
                }
                .contextMenu {
                    LibraryButton(card.summary)
                    MarkButtons(card: card, range: .all)
                }
            } else {
                Text("Not in TorBox").font(.system(size: 32)).foregroundStyle(Color.quiet).frame(minHeight: 84)
                Button("Back") { _ = navigation.path.popLast() }
            }
            LibraryButton(card.summary)
        }
        .buttonStyle(PillButton(height: 92))
    }

    // MARK: Episodes

    /// The seasons in TorBox and The Movie Database, with Specials last.
    private func seasonNumbers(_ card: TitleCard) -> [Int] {
        Set(card.seasons).union(details?.seasons.map(\.number) ?? []).sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }
    }

    private func episodeNumbers(_ card: TitleCard, _ season: Int) -> [Int] {
        Set(card.episodes(in: season)).union(episodes[season]?.map(\.number) ?? []).sorted()
    }

    private func name(ofSeason number: Int) -> String {
        number == 0 ? "Specials" : details?.seasons.first { $0.number == number }?.name ?? "Season \(number)"
    }

    @ViewBuilder
    private func shows(_ card: TitleCard) -> some View {
        let all = seasonNumbers(card)
        if let shown = season ?? all.first {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(all, id: \.self) { number in
                            Button(name(ofSeason: number)) { season = number }
                                .buttonStyle(PillButton(isOn: number == shown, height: 72))
                                .contextMenu { if card.canMark { MarkButtons(card: card, range: .season(number)) } }
                        }
                        if shown == 0 {
                            Menu(specialLength == .any ? "Length" : specialLength.title) {
                                Picker("Length", selection: $specialLength) { ForEach(SpecialLength.allCases) { Text($0.title).tag($0) } }
                            }
                            .menuStyle(.button)
                            .buttonStyle(PillButton(isOn: specialLength != .any, height: 72))
                        }
                    }
                    .padding(.vertical, Measure.rowRoom)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .focusSection()
                episodeRow(card, shown)
            }
        }
    }

    private func episodeRow(_ card: TitleCard, _ shown: Int) -> some View {
        let all = episodeNumbers(card, shown)
        let numbers = shown == 0 ? all.filter { number in specialLength.fits(details(shown, number)?.minutes) } : all
        return Group {
            if numbers.isEmpty {
                Text(all.isEmpty ? "Loading" : "Nothing matches this length.").font(.system(size: 32)).foregroundStyle(Color.quiet)
                    .frame(height: Measure.still.height, alignment: .topLeading)
            } else {
                ScrollViewReader { scroll in
                    CardRow(title: "") {
                        ForEach(numbers, id: \.self) { EpisodeCard(card: card, season: shown, number: $0, details: details(shown, $0)).id($0) }
                    }
                    .task(id: shown) {
                        guard let current = card.current(app.positions), current.season == shown else { return }
                        // The row has to be laid out before it can move.
                        try? await Task.sleep(for: .milliseconds(20))
                        if !Task.isCancelled { scroll.scrollTo(current.episode, anchor: .leading) }
                    }
                }
            }
        }
    }

    private func details(_ season: Int, _ number: Int) -> EpisodeDetails? { episodes[season]?.first { $0.number == number } }

    // MARK: A folder

    private func files(_ card: TitleCard) -> some View {
        let videos = card.entries.map(\.video).sorted { Library.inOrder($0.title, $1.title) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 30, alignment: .top), count: 3), spacing: 30) {
            ForEach(videos) { video in
                let record = app.positions[video.id]
                Button { TVPlayback.shared.play(video) } label: {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(video.title).font(.system(size: 32, weight: .semibold)).lineLimit(2, reservesSpace: true)
                        if let record, record.watched {
                            Label("Watched", systemImage: "checkmark").font(.system(size: 26))
                        } else if let record, record.position >= 1 {
                            Text(timeLeft(record.timeLeft)).font(.system(size: 26))
                            ShareLine(share: record.share)
                        } else {
                            Text(video.size.formatted(.byteCount(style: .file))).font(.system(size: 26))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                }
                .buttonStyle(LineButton())
                .contextMenu {
                    Button("Play from the beginning", systemImage: "backward.end") { TVPlayback.shared.play(video, from: 0) }
                    Button(record?.watched == true ? "Mark as unwatched" : "Mark as watched", systemImage: record?.watched == true ? "circle" : "checkmark.circle") {
                        app.mark(video, watched: record?.watched != true)
                    }
                }
            }
        }
        .padding(.vertical, Measure.rowRoom)
        .focusSection()
    }
}

private struct EpisodeCard: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    var card: TitleCard
    var season: Int
    var number: Int
    var details: EpisodeDetails?

    var body: some View {
        let place = TitleCard.Place(season: season, episode: number)
        let record = card.record(season: season, episode: number, app.positions)
        let video = card.version(season: season, episode: number, app.positions)
        Button { press(video) } label: {
            VStack(alignment: .leading, spacing: 4) {
                CardPicture(
                    url: (details?.still ?? card.summary?.backdrop).flatMap { MovieDatabase.picture($0, .wide) }, size: Measure.still,
                    isWatched: record?.watched == true, share: record.flatMap { !$0.watched && $0.position >= 1 ? $0.share : nil }
                ) { NameTile(name: "Episode \(number)") }
                .padding(.bottom, 12)
                Group {
                    Text((["Episode \(number)"] + (details?.minutes.map { [length($0)] } ?? []) + (video == nil ? ["not in TorBox"] : [])).joined(separator: ", "))
                    if let aired = details?.aired.flatMap(Self.date) { Text("First released \(aired)") }
                }
                .font(.system(size: 26)).foregroundStyle(Color.quiet).lineLimit(1)
                Text(details?.name ?? video.map { TitleStore.shared.name(of: $0) } ?? "").font(.system(size: 28, weight: .semibold)).lineLimit(1)
                if let overview = details?.overview, !overview.isEmpty {
                    Text(overview).font(.system(size: 25)).foregroundStyle(Color.quiet).lineLimit(3).multilineTextAlignment(.leading)
                }
            }
            .frame(width: Measure.still.width, alignment: .topLeading)
        }
        .buttonStyle(CardButton())
        .contextMenu {
            if let video {
                FilesButton(card: card, place: place)
                AddonsButton(choice: .of(card, place: place))
                Button("Play from the beginning", systemImage: "backward.end") { TVPlayback.shared.play(video, from: 0) }
                MarkButtons(card: card, range: .place(place))
                if app.isContinuing(video) {
                    Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
                }
            } else {
                AddonsButton(choice: .of(card, place: place))
                if card.canMark { MarkButtons(card: card, range: .place(place)) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func press(_ video: Video?) {
        if video != nil {
            navigation.play(card, season: season, episode: number)
        } else if let title = card.summary?.id, StremioStore.shared.isReady {
            navigation.open(.streams(.init(title: title, name: card.name, season: season, episode: number)))
        } else {
            navigation.say("This episode is not in TorBox.")
        }
    }

    private static func date(_ text: String) -> String? {
        (try? Date("\(text)T12:00:00Z", strategy: .iso8601))?.formatted(date: .abbreviated, time: .omitted)
    }
}
