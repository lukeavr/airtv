import SwiftUI

/// What a title's addon Play button opens: the streams the addons offer, as each of them answers, and the wait while a chosen one is
/// added to TorBox or opened.
struct StremioView: View {
    /// What to look streams up for.
    var id: TitleID
    var name: String
    var season: Int?
    var episode: Int?
    /// The addon the current video came from, if any. When it offers a stream, that stream is added at once
    /// instead of showing the list, so that the next episode can come from the same addon.
    var preferProvider: String? = nil
    /// Plays the video once it has been added to TorBox.
    var play: (Video) -> Void

    init(id: TitleID, name: String, season: Int?, episode: Int?, preferProvider: String? = nil, play: @escaping (Video) -> Void) {
        self.id = id
        self.name = name
        self.season = season
        self.episode = episode
        self.preferProvider = preferProvider
        self.play = play
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    /// Nil until the addons have been asked.
    @State private var found: StreamList?
    /// Something was chosen by hand, so that no stream is taken at once any more.
    @State private var isTouched = false
    /// The stream being added, while it is being added or after it failed.
    @State private var adding: StremioStream?
    @State private var failure: String?
    /// The season and episode actually asked for, once a show's first episode has been found.
    @State private var askedSeason: Int?
    @State private var askedEpisode: Int?
    @State private var work: Task<Void, Never>?

    private let stremio = StremioStore.shared

    // MARK: The title

    /// The menu and the end of the word Close, across the window. They are measured, so that a long title stays clear of the button.
    @State private var menu: CGRect?
    @State private var closeEnd: CGFloat?

    private var title: String { askedSeason.map { "\(name) S\($0) E\(askedEpisode ?? 1)" } ?? name }

    /// As much room is kept free on the right as the Close button takes on the left, so that the title is in the middle of the menu.
    private var titleWidth: CGFloat {
        guard let menu, let closeEnd else { return 180 }
        // The button goes on for about 14 points after its word, and 10 more keep the title off it.
        return max(120, menu.width - 2 * (closeEnd - menu.minX + 24))
    }

    // MARK: Room around the filters

    /// The middle of the Close button and the end of the system's bar, from the top of the window. They are measured, because the bar's own
    /// height differs between devices. Neither depends on what is laid out with them here, so this cannot go round in circles.
    @State private var closeMiddle: CGFloat?
    @State private var barEnd: CGFloat?
    /// The system's round buttons in a bar.
    private static let buttonHeight: CGFloat = 44

    /// From the bottom of the Close button to the end of the bar.
    private var belowClose: CGFloat {
        guard let closeMiddle, let barEnd else { return 4 }
        return min(max(barEnd - closeMiddle - Self.buttonHeight / 2, -8), 24)
    }

    /// From the Close button to the filters, and the same from the filters to the number of streams. The frosting ends half way in the first.
    private var gap: CGFloat { max(FilterRoom.gap, belowClose) }
    private var frostingEnd: CGFloat { gap / 2 - belowClose }

    var body: some View {
        NavigationStack {
            Group {
                if let adding { addingView(adding) } else { list(found ?? stremio.emptyList) }
            }
            .pickerPage(frostingEnd: frostingEnd)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { barEnd = $0 }
            .onGeometryChange(for: CGRect.self) {
                // Only its place from left to right, because the menu slides up when it opens.
                let frame = $0.frame(in: .global)
                return CGRect(x: frame.minX.rounded(), y: 0, width: frame.width.rounded(), height: 0)
            } action: { menu = $0 }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .principal) { StreamTitle(text: title, colour: Appearance.shared.barText(scheme)).frame(width: titleWidth) }
            }
        }
        .tint(.accentLine)
        .pickerSheet()
        .task {
            // A show needs an episode. Without one, its first season and episode are used.
            var wanted = (season: season, episode: episode)
            if id.kind == .show, wanted.season == nil {
                let titles = TitleStore.shared
                if let details = await titles.details(id), let first = details.seasons.map(\.number).sorted(by: { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }).first {
                    let episodes = await titles.episodes(id, season: first)
                    wanted = (first, episodes.first?.number ?? 1)
                }
            }
            guard !Task.isCancelled else { return }
            askedSeason = wanted.season
            askedEpisode = wanted.episode
            await stremio.streams(of: id, season: wanted.season, episode: wanted.episode) { list in
                withAnimation(.easeOut(duration: 0.2)) { found = list }
                // A next episode prefers the addon the current one came from, when it has a stream for it.
                if let preferProvider, !isTouched, adding == nil, let match = list.next(from: preferProvider, stremio.filter) { choose(match) }
            }
        }
        .onDisappear { work?.cancel() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Text("Close")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY.rounded() } action: { closeMiddle = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX.rounded() } action: { closeEnd = $0 }
        }
    }

    private func list(_ list: StreamList) -> some View {
        let filter = stremio.filter
        let rows = list.rows(filter)
        let problems = list.problems(filter)
        return List {
            Section {
                // One row, so that the list adds no space of its own between the filters and the number of streams.
                VStack(alignment: .leading, spacing: 0) {
                    StreamFilterBar(filter: Binding(get: { stremio.filter }, set: { (isTouched, stremio.filter) = (true, $0) }), list: list)
                    status(rows.count, list.waiting(filter))
                        .padding(.top, FilterRoom.above(.subheadline, gap))
                        .padding(.leading, 16)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listSectionMargins(.vertical, 0)
            if !problems.isEmpty {
                Section { ForEach(problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }.cardRows() }
            }
            if let nothing = list.nothing(filter) {
                Section { Label(nothing, systemImage: "play.slash").foregroundStyle(.secondary).cardRows() }
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        Button { choose(row.stream) } label: { line(row) }.buttonStyle(.plain)
                    }
                    .cardRows()
                }
                .listSectionMargins(.top, 8)
            }
        }
        // The list starts at the end of the bar, or of its frosting when that goes on below it.
        .contentMargins(.top, gap - belowClose - max(0, frostingEnd), for: .scrollContent)
    }

    /// How many streams there are so far, and which addons are still being asked.
    @ViewBuilder private func status(_ count: Int, _ waiting: String?) -> some View {
        if count > 0 || waiting != nil {
            HStack(spacing: 8) {
                if count > 0 { Text(count == 1 ? "1 stream" : "\(count) streams").fontWeight(.semibold) }
                if let waiting {
                    ProgressView().controlSize(.mini)
                    Text(waiting).lineLimit(1)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func line(_ row: StreamList.Row) -> some View {
        let stream = row.stream
        return VStack(alignment: .leading, spacing: 4) {
            Text(StremioStore.describe(stream)).font(.headline).lineLimit(2)
            if !stream.quality.isEmpty {
                Text(stream.quality).font(.footnote).foregroundStyle(Color.accentLine)
            }
            HStack(spacing: 12) {
                if let seeders = stream.seeders {
                    HStack(spacing: 2) {
                        Image(systemName: "person.2.fill")
                        Text("\(seeders)")
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(seeders) seeders")
                }
                if !stream.languages.isEmpty {
                    Text(StremioRule.languageLine(stream.languages))
                        .lineLimit(1)
                        .accessibilityLabel("Languages: \(stream.languages.joined(separator: ", "))")
                }
                if stream.subtitles {
                    Image(systemName: "captions.bubble")
                        .accessibilityLabel("Subtitles")
                }
                if let size = stream.size { Text(size.formatted(.byteCount(style: .file))) }
                if let service = stream.service { Text(service.name).lineLimit(1) }
                Text(row.addon).lineLimit(1)
                if stream.waits { Image(systemName: "hourglass").accessibilityLabel("Not ready yet") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func addingView(_ stream: StremioStream) -> some View {
        if let failure {
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                Text(failure).multilineTextAlignment(.center).foregroundStyle(.secondary)
                HStack {
                    Button("Try again") { choose(stream) }
                    Button("Close") { self.adding = nil }
                }
            }
            .padding(32)
        } else {
            VStack(spacing: 20) {
                ProgressView().controlSize(.large)
                Text(stream.link == nil ? "Adding to Torbox, please wait." : "Opening the stream, please wait.").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Button("Cancel") {
                    work?.cancel()
                    self.adding = nil
                }
                .buttonStyle(.bordered)
            }
            .padding(32)
        }
    }

    private func choose(_ stream: StremioStream) {
        work?.cancel()
        isTouched = true
        adding = stream
        failure = nil
        work = Task {
            do {
                let video = try await stremio.addPlayable(stream, titleName: name, id: id, season: askedSeason, episode: askedEpisode)
                guard !Task.isCancelled else { return }
                // The presenter closes this sheet and plays the video once it has closed.
                play(video)
            } catch is CancellationError {
                // Cancelled by hand.
            } catch let error as TorBoxError {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            } catch {
                guard !Task.isCancelled else { return }
                failure = stream.link == nil ? "The video could not be added." : "The stream could not be opened."
            }
        }
    }
}

/// Presents the addon streams, and plays the chosen video once the sheet has closed.
/// Playing while the sheet is still going away would be refused by the system.
private struct StremioSheet: ViewModifier {
    @Binding var isPresented: Bool
    var id: TitleID?
    var name: String
    var season: Int?
    var episode: Int?
    var preferProvider: String?
    var isDark: Bool
    var play: (Video) -> Void
    @State private var pending: Video?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            if let video = pending {
                pending = nil
                play(video)
            }
        }) {
            if let id {
                StremioView(id: id, name: name, season: season, episode: episode, preferProvider: preferProvider) { video in
                    pending = video
                    isPresented = false
                }
                .sheetLook(isDark: isDark)
            }
        }
    }
}

extension View {
    /// The title's addon streams, presented as a sheet. `play` runs after the sheet has closed.
    /// With `preferProvider`, a stream from that addon is added at once instead of listing the streams, when it has one.
    /// `isDark` is for the screens that are dark in light mode too: a title's page and the player.
    func stremioSheet(
        isPresented: Binding<Bool>, id: TitleID?, name: String, season: Int?, episode: Int?,
        preferProvider: String? = nil, isDark: Bool, play: @escaping (Video) -> Void
    ) -> some View {
        modifier(StremioSheet(
            isPresented: isPresented, id: id, name: name, season: season, episode: episode, preferProvider: preferProvider,
            isDark: isDark, play: play
        ))
    }
}

/// The addon Play button of a title's page: opens the stream list when an addon is configured.
struct StremioPlayButton: View {
    var id: TitleID?
    var name: String
    var season: Int?
    var episode: Int?
    var play: (Video) -> Void

    @State private var shows = false
    private let stremio = StremioStore.shared

    var body: some View {
        if let id, stremio.isReady {
            Button { shows = true } label: {
                Label("Play", systemImage: "play.fill").font(.headline).frame(minWidth: 160, minHeight: 36)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAccent)
            .tint(.accentFill)
            .stremioSheet(isPresented: $shows, id: id, name: name, season: season, episode: episode, isDark: true, play: play)
        }
    }
}

/// The title of the stream list, a little smaller than the 30 points of the page titles. A long one gets smaller, then takes two lines. If even
/// that is too short, its middle is left out, so that the season and episode at the end stay.
private struct StreamTitle: View {
    var text: String
    var colour: Color

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(26)
            line(23)
            line(20)
            Text(text).font(.system(size: 17, weight: .bold)).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(colour)
        .accessibilityAddTraits(.isHeader)
    }

    private func line(_ size: CGFloat) -> some View { Text(text).font(.system(size: size, weight: .bold)).lineLimit(1) }
}
