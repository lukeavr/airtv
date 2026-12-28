import SwiftUI

/// How long a show's Specials have to be. A Special with no length counts as any length.
private enum SpecialLength: String, CaseIterable, Identifiable {
    case any, short, medium, long

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any length"
        case .short: "Under 30 min"
        case .medium: "30 to 60 min"
        case .long: "Over 60 min"
        }
    }
}

/// A movie or show: a large picture, what it is about, its episodes and the people in it.
struct TitleView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var width
    var id: String
    @State private var details: TitleDetails?
    @State private var season: Int?
    @State private var episodes: [Int: [EpisodeDetails]] = [:]
    @State private var showsAll = false
    @State private var fixes = false
    @State private var choice: StremioChoice?
    @State private var fileName: String?
    @State private var specialLength = SpecialLength.any
    private let titles = TitleStore.shared

    private static let margin = 28.0

    var body: some View {
        if let card = titles.card(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    top(card)
                    if card.kind == .show, !seasonNumbers(card).isEmpty { seasons(card) }
                    if card.kind == .show, hasSpecialEpisodes(card), season != 0 { specialsSection(card) }
                    if let details { people(details) }
                    about(card)
                }
                .padding(.bottom, 40)
            }
            .ignoresSafeArea(edges: .top)
            .searchesPlace()
            .background { TitleArt(path: card.summary?.backdrop ?? card.summary?.poster) }
            .environment(\.colorScheme, .dark)
            // Its own background and text, whatever the wallpaper is.
            .environment(\.cardScheme, nil)
            .environment(\.isOverWallpaper, false)
            .containerBackground(.black, for: .navigation)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !card.entries.isEmpty || (StremioStore.shared.isReady && card.summary?.id != nil) { menu(card) }
            }
            .sheet(isPresented: $fixes) {
                FixTitleView(card: card) { chosen in
                    // The page now belongs to another title.
                    if !navigation.path.isEmpty { navigation.path.removeLast() }
                    if let new = titles.catalogue.card(chosen) { navigation.path.append(new.route) }
                }
                .sheetLook(isDark: true)
            }
            .stremioChoice($choice)
            .alert("Original file name", isPresented: Binding(get: { fileName != nil }, set: { if !$0 { fileName = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(fileName ?? "")
            }
            .task(id: id) {
                season = season ?? card.current(app.positions)?.season ?? card.seasons.first
                if let title = card.summary?.id { details = await titles.details(title) }
                season = season ?? seasonNumbers(card).first
            }
            .onChange(of: card.current(app.positions)) { _, place in
                // The next episode after watching one can be in another season.
                if let place { season = place.season }
            }
            .task(id: season) {
                guard let season, episodes[season] == nil, let title = card.summary?.id else { return }
                episodes[season] = await titles.episodes(title, season: season)
            }
            .task(id: hasSpecials(card)) {
                guard hasSpecials(card), season != 0, episodes[0] == nil, let title = card.summary?.id else { return }
                episodes[0] = await titles.episodes(title, season: 0)
            }
        } else {
            ContentUnavailableView("This title is no longer in TorBox", systemImage: "film").pageBackground(isGrouped: false)
        }
    }

    /// The seasons in TorBox and The Movie Database, with Specials last.
    private func seasonNumbers(_ card: TitleCard) -> [Int] {
        let all = Set(card.seasons).union(details?.seasons.map(\.number) ?? [])
        return all.sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }
    }

    private func episodeNumbers(_ card: TitleCard, _ season: Int) -> [Int] {
        Set(card.episodes(in: season)).union(episodes[season]?.map(\.number) ?? []).sorted()
    }

    private func hasSpecials(_ card: TitleCard) -> Bool {
        seasonNumbers(card).contains(0)
    }

    private func hasSpecialEpisodes(_ card: TitleCard) -> Bool {
        !episodeNumbers(card, 0).isEmpty
    }

    /// The Specials whose length matches the chosen filter. Those with no known length are always shown.
    private func specials(_ card: TitleCard) -> [Int] {
        let all = episodeNumbers(card, 0)
        guard specialLength != .any else { return all }
        return all.filter { number in
            guard let minutes = episodes[0]?.first(where: { $0.number == number })?.minutes else { return true }
            switch specialLength {
            case .any: return true
            case .short: return minutes < 30
            case .medium: return minutes >= 30 && minutes <= 60
            case .long: return minutes > 60
            }
        }
    }

    // MARK: The top

    private func top(_ card: TitleCard) -> some View {
        Picture(url: (card.summary?.backdrop).flatMap { MovieDatabase.picture($0, .full) }) {
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .frame(height: width == .regular ? 620 : 560)
        // The picture fades into its own frosted copy behind the page.
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 0.98)], startPoint: .top, endPoint: .bottom) }
        .overlay {
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.3), .init(color: .black.opacity(0.45), location: 0.75), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 12) {
                Text(card.name).font(.system(size: width == .regular ? 48 : 34, weight: .bold)).lineLimit(3).minimumScaleFactor(0.6)
                let genres = details?.summary.genres ?? card.summary?.genres ?? []
                Text(([card.kind == .show ? "TV show" : "Movie"] + genres.prefix(3)).joined(separator: " · ")).font(.subheadline.weight(.medium))
                facts(card)
                buttons(card).padding(.vertical, 4)
                if let overview = card.summary?.overview, !overview.isEmpty {
                    Text(overview)
                        .lineLimit(showsAll ? nil : 3)
                        .frame(maxWidth: 640, alignment: .leading)
                        .onTapGesture { withAnimation { showsAll.toggle() } }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Self.margin)
        }
    }

    private func facts(_ card: TitleCard) -> some View {
        HStack(spacing: 12) {
            if let year = card.year { Text(String(year)) }
            if card.kind == .show {
                let count = seasonNumbers(card).filter { $0 != 0 }.count
                if count > 0 { Text(count == 1 ? "1 season" : "\(count) seasons") }
            } else if let minutes = details?.minutes, minutes > 0 {
                Text(length(minutes))
            }
            if let certificate = details?.certificate {
                Text(certificate).font(.caption.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.6)) }
            }
            if let rating = card.summary?.rating {
                Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill").labelStyle(.titleAndIcon)
                    .accessibilityLabel("Rated \(rating.formatted(.number.precision(.fractionLength(1)))) out of 10")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.8))
    }

    private func buttons(_ card: TitleCard) -> some View {
        let place = card.current(app.positions)
        let menuPlace = card.menuPlace(app.positions)
        let record = card.record(season: place?.season, episode: place?.episode, app.positions)
        let hasStarted = record.map { !$0.watched && $0.position >= 1 } ?? false
        let video = card.version(season: place?.season, episode: place?.episode, app.positions)
        // A show that is not in TorBox has no place yet; the season on screen and its first episode are used.
        let addonSeason = place?.season ?? (card.kind == .show ? season : nil)
        let addonEpisode = place?.episode ?? (card.kind == .show ? episodeNumbers(card, addonSeason ?? 0).first : nil)
        return HStack(spacing: 12) {
            if let video {
                Button { navigation.play(card, video, season: place?.season, episode: place?.episode) } label: {
                    VStack(spacing: 2) {
                        Label((hasStarted ? "Resume" : "Play") + (place.map { " S\($0.season) E\($0.episode)" } ?? ""), systemImage: "play.fill").font(.headline)
                        if hasStarted, let record { Text(timeLeft(record.timeLeft)).font(.caption) }
                    }
                    .frame(minWidth: 160, minHeight: 36)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAccent)
                .tint(.accentFill)
                .contextMenu {
                    TorBoxButton(card: card, place: menuPlace)
                    StremioAddonsButton(choice: StremioChoice.of(card, place: menuPlace)) { choice = $0 }
                    Button("Play from the beginning", systemImage: "backward.end") { navigation.play(video, from: 0) }
                    WatchedButtons(card: card, range: place.map { .place($0) } ?? .all)
                    if app.isContinuing(video) {
                        Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
                    }
                    Button("Show original file name", systemImage: "doc") { fileName = video.fileName }
                }
                .accessibilityHint("Touch and hold to choose where to play")
            } else if let id = card.summary?.id, StremioStore.shared.isReady {
                StremioPlayButton(id: id, name: card.name, season: addonSeason, episode: addonEpisode) { video in
                    navigation.play(video)
                }
                .contextMenu {
                    StremioAddonsButton(choice: StremioChoice(title: id, name: card.name, season: addonSeason, episode: addonEpisode)) { choice = $0 }
                }
            } else {
                Label("Not in TorBox", systemImage: "tray").font(.headline).foregroundStyle(.white.opacity(0.8)).frame(minHeight: 36).padding(.trailing, 8)
            }
            if hasStarted, let video {
                Button("From the beginning", systemImage: "backward.end.fill") { navigation.play(video, from: 0) }
                    .labelStyle(.iconOnly).buttonStyle(.glass)
            }
            if let trailer = details?.trailer, let link = URL(string: "https://www.youtube.com/watch?v=\(trailer)") {
                Link(destination: link) {
                    Label("Trailer", systemImage: "movieclapper")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 36, minHeight: 36)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Trailer")
            }
        }
        .controlSize(.large)
    }

    private func menu(_ card: TitleCard) -> some View {
        Menu("More", systemImage: "ellipsis") {
            TorBoxButton(card: card, place: card.menuPlace(app.positions))
            StremioAddonsButton(choice: StremioChoice.of(card, place: card.menuPlace(app.positions))) { choice = $0 }
            if !card.entries.isEmpty { WatchedButtons(card: card, range: .all) }
            if !card.entries.isEmpty, !titles.key.isEmpty { Button("Change this title", systemImage: "magnifyingglass") { fixes = true } }
        }
    }

    // MARK: Episodes

    private func seasons(_ card: TitleCard) -> some View {
        let all = seasonNumbers(card)
        let shown = season ?? all[0]
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
                Menu {
                    Picker("Season", selection: Binding(get: { shown }, set: { season = $0 })) {
                        ForEach(all, id: \.self) { Text(name(ofSeason: $0)).tag($0) }
                    }
                    if !card.entries.isEmpty { Section { WatchedButtons(card: card, range: .season(shown)) } }
                } label: {
                    HStack(spacing: 6) {
                        Text(name(ofSeason: shown)).font(.title2.bold())
                        if all.count > 1 || !card.entries.isEmpty { Image(systemName: "chevron.down").font(.headline).foregroundStyle(.secondary) }
                    }
                }
                .disabled(all.count < 2 && card.entries.isEmpty)
                .foregroundStyle(.white)
                if hasSpecialEpisodes(card) {
                    Menu {
                        Picker("Length", selection: $specialLength) {
                            ForEach(SpecialLength.allCases) { option in Text(option.title).tag(option) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(specialLength.title).font(.title2.bold())
                            Image(systemName: "chevron.down").font(.headline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Length, \(specialLength.title)")
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, Self.margin)
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(shown == 0 ? specials(card) : episodeNumbers(card, shown), id: \.self) { number in
                            EpisodeCard(card: card, season: shown, number: number, details: episodes[shown]?.first { $0.number == number }).id(number)
                        }
                    }
                    .padding(.horizontal, Self.margin)
                }
                .scrollIndicators(.hidden)
                .task(id: shown) {
                    let current = card.current(app.positions)
                    let target = current?.season == shown ? current?.episode : episodeNumbers(card, shown).first
                    // The row has to be laid out before it can move. This ends when the page closes.
                    try? await Task.sleep(for: .milliseconds(20))
                    if let target, !Task.isCancelled { scroll.scrollTo(target, anchor: .leading) }
                }
            }
        }
    }

    /// The show's Specials, also those that are not in TorBox, below its episodes.
    private func specialsSection(_ card: TitleCard) -> some View {
        let all = specials(card)
        return VStack(alignment: .leading, spacing: 16) {
            Text("Specials").font(.title2.bold()).padding(.horizontal, Self.margin)
            if all.isEmpty {
                Text("Nothing matches this length.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, Self.margin)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(all, id: \.self) { number in
                            EpisodeCard(card: card, season: 0, number: number, details: episodes[0]?.first { $0.number == number }).id(number)
                        }
                    }
                    .padding(.horizontal, Self.margin)
                }
                .scrollIndicators(.hidden)
            }
        }
        .foregroundStyle(.white)
    }

    private func name(ofSeason number: Int) -> String {
        details?.seasons.first { $0.number == number }?.name ?? (number == 0 ? "Specials" : "Season \(number)")
    }

    // MARK: People and facts

    @ViewBuilder
    private func people(_ details: TitleDetails) -> some View {
        let all = details.makers + details.cast
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("Cast and crew").font(.title2.bold()).padding(.horizontal, Self.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        // Someone can be both cast and crew.
                        ForEach(all.indices, id: \.self) { index in
                            let person = all[index]
                            VStack(spacing: 6) {
                                Picture(url: person.photo.flatMap { MovieDatabase.picture($0, .person) }) {
                                    Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                                }
                                .frame(width: 104, height: 104)
                                .clipShape(.circle)
                                Text(person.name).font(.footnote.weight(.medium))
                                Text(person.role).font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(width: 116)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, Self.margin)
                }
                .scrollIndicators(.hidden)
            }
            .foregroundStyle(.white)
        }
    }

    private func about(_ card: TitleCard) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("About").font(.title2.bold())
            if let tagline = details?.tagline, !tagline.isEmpty { Text(tagline).italic().foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 24, alignment: .topLeading)], alignment: .leading, spacing: 16) {
                ForEach(facts(about: card)) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.footnote).foregroundStyle(.secondary)
                        Text(row.value).font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Self.margin)
    }

    private struct Fact: Identifiable {
        var id: String { name }
        var name: String
        var value: String
    }

    private func facts(about card: TitleCard) -> [Fact] {
        var rows: [Fact] = []
        func add(_ name: String, _ value: String?) { if let value, !value.isEmpty { rows.append(.init(name: name, value: value)) } }
        if let details {
            add("Original title", details.summary.originalName == card.name ? nil : details.summary.originalName)
            add(card.kind == .show ? "First shown" : "Released", details.released.flatMap(date))
            add("Status", details.status)
            if card.kind == .show, let minutes = details.minutes { add("Usual length", length(minutes)) }
            add("Genres", details.summary.genres.joined(separator: ", "))
            add(card.kind == .show ? "Network" : "Studio", details.studios.joined(separator: ", "))
            add("Languages", details.languages.joined(separator: ", "))
            add("Country", details.countries.map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }.joined(separator: ", "))
        }
        let count = card.entries.count
        if count > 0 { add("In TorBox", "\(count == 1 ? "1 file" : "\(count) files"), \(card.size.formatted(.byteCount(style: .file)))") }
        return rows
    }

    private func date(_ text: String) -> String? {
        (try? Date("\(text)T12:00:00Z", strategy: .iso8601))?.formatted(date: .long, time: .omitted)
    }
}

private func length(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min" }

private struct EpisodeCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var size
    var card: TitleCard
    var season: Int
    var number: Int
    var details: EpisodeDetails?
    @State private var choice: StremioChoice?
    @State private var fileName: String?
    private let titles = TitleStore.shared
    private let stremio = StremioStore.shared

    var body: some View {
        let width = size == .regular ? 420.0 : 300.0
        let record = card.record(season: season, episode: number, app.positions)
        let video = card.version(season: season, episode: number, app.positions)
        let canAddon = video == nil && stremio.isReady && card.summary?.id != nil
        let place = TitleCard.Place(season: season, episode: number)
        Button {
            if let video { navigation.play(card, video, season: season, episode: number) }
            else if canAddon, let id = card.summary?.id { choice = StremioChoice(title: id, name: card.name, season: season, episode: number) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Picture(url: (details?.still ?? card.summary?.backdrop).flatMap { MovieDatabase.picture($0, .wide) }) {
                    Image(systemName: "play.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
                // A set size, because the row would otherwise make the picture smaller to fit its height.
                .frame(width: width, height: width * 9 / 16)
                .watchedMark(record?.watched == true)
                .overlay(alignment: .bottom) {
                    if let record, !record.watched, record.position >= 1 { ProgressLine(share: record.share).padding(10) }
                }
                .clipShape(.rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Episode \(number)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text(details?.name ?? video.map { titles.name(of: $0) } ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let overview = details?.overview, !overview.isEmpty {
                        Text(overview).font(.footnote).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                    }
                    if let minutes = details?.minutes { Text(length(minutes)).font(.caption).foregroundStyle(.secondary) }
                    if let aired = details?.aired, let shown = airDate(aired) {
                        Text("First released \(shown)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(video != nil || canAddon)
        .accessibilityRemoveTraits(video == nil && !canAddon ? .isButton : [])
        .foregroundStyle(.white)
        .stremioChoice($choice)
        .alert("Original file name", isPresented: Binding(get: { fileName != nil }, set: { if !$0 { fileName = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileName ?? "")
        }
        .contextMenu {
            if video != nil { TorBoxButton(card: card, place: place) }
            StremioAddonsButton(choice: StremioChoice.of(card, place: place)) { choice = $0 }
            if let video {
                Button("Play from the beginning", systemImage: "backward.end") { navigation.play(video, from: 0) }
                WatchedButtons(card: card, range: .place(place))
                if app.isContinuing(video) {
                    Button("Remove from Continue Watching", systemImage: "minus.circle") { app.removeFromContinueWatching(video) }
                }
                Button("Show original file name", systemImage: "doc") { fileName = video.fileName }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A date such as 2020-03-01, written out in the device's language.
private func airDate(_ text: String) -> String? {
    (try? Date("\(text)T12:00:00Z", strategy: .iso8601))?.formatted(date: .long, time: .omitted)
}

/// Finds the right title by hand. It starts with titles that share words with the card.
struct FixTitleView: View {
    @Environment(\.dismiss) private var dismiss
    var card: TitleCard
    /// The ID of the card after the change.
    var done: (String) -> Void
    @State private var text = ""
    @State private var results: [TitleSummary] = []
    @State private var isLooking = true
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section(text.isEmpty ? "Suggestions" : "Results") {
                    if isLooking { ProgressView().frame(maxWidth: .infinity).cardRows() }
                    if let problem { Text(problem).foregroundStyle(.secondary).cardRows() }
                    ForEach(results, id: \.id) { result in
                        Button { choose(result) } label: { row(result) }.foregroundStyle(.primary)
                    }
                    .cardRows()
                }
                if card.summary != nil {
                    Section { Button("Use the TorBox name instead") { choose(nil) }.cardRows() }
                }
            }
            .pageBackground()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search The Movie Database")
            .autocorrectionDisabled()
            .navigationTitle(card.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .task(id: text) {
            isLooking = true
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            do {
                let store = TitleStore.shared
                let found = text.isEmpty ? try await store.suggestions(for: card) : try await store.explore(.search(text), page: 1).titles
                guard !Task.isCancelled else { return }
                results = found
                problem = found.isEmpty ? "Nothing found. Try other words in the search bar." : nil
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            isLooking = false
        }
    }

    private func row(_ result: TitleSummary) -> some View {
        HStack(spacing: 14) {
            Picture(url: result.poster.flatMap { MovieDatabase.picture($0, .person) }) { Color(.secondarySystemFill) }
                .frame(width: 54, height: 81)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(result.name).font(.headline)
                    if result.id == card.summary?.id { Image(systemName: "checkmark").foregroundStyle(Color.accentLine).accessibilityLabel("In use now") }
                }
                Text([result.id.kind == .show ? "TV show" : "Movie", result.year.map(String.init)].compactMap { $0 }.joined(separator: ", "))
                    .foregroundStyle(.secondary)
                Text(result.overview).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func choose(_ title: TitleSummary?) {
        let video = card.entries[0].video.id
        Task {
            await TitleStore.shared.choose(title, for: card)
            dismiss()
            if let new = TitleStore.shared.catalogue.card(for: video), new.id != card.id { done(new.id) }
        }
    }
}
