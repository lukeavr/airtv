import SwiftUI

/// What a title's addon Play button opens: the streams the addons offer, and the wait while a chosen one is added to TorBox.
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
    @State private var streams: [StremioStream] = []
    @State private var problems: [String] = []
    @State private var isLooking = true
    /// The stream being added, while it is being added or after it failed.
    @State private var adding: StremioStream?
    @State private var failure: String?
    /// The season and episode actually asked for, once a show's first episode has been found.
    @State private var askedSeason: Int?
    @State private var askedEpisode: Int?
    @State private var work: Task<Void, Never>?

    private let stremio = StremioStore.shared

    var body: some View {
        NavigationStack {
            Group {
                if let adding {
                    addingView(adding)
                } else if isLooking {
                    ProgressView("Looking for streams…")
                } else if streams.isEmpty {
                    ContentUnavailableView {
                        Label("No streams", systemImage: "play.slash")
                    } description: {
                        Text(problems.isEmpty ? "The addons have nothing for this title." : problems.joined(separator: "\n"))
                    }
                } else {
                    list
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background(Color.black)
            .navigationTitle(askedSeason.map { "\(name) S\($0) E\(askedEpisode ?? 1)" } ?? name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        // The stream list is always dark, with white text, even when the rest of the app is in light mode.
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .tint(.amber)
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
            let found = await stremio.streams(of: id, season: wanted.season, episode: wanted.episode)
            guard !Task.isCancelled else { return }
            // The highest quality first, then the most seeders, then the largest.
            let sorted = Self.sorted(found.streams)
            streams = sorted
            problems = found.problems
            isLooking = false
            // A next episode prefers the addon the current one came from, when it has a stream for it.
            if let preferProvider, let match = sorted.first(where: { $0.addon == preferProvider }) {
                choose(match)
            }
        }
        .onDisappear { work?.cancel() }
    }

    /// The highest quality first, then the most seeders, then the largest.
    private static func sorted(_ found: [StremioStream]) -> [StremioStream] {
        found.sorted { first, second in
            if (first.quality.isEmpty ? 0 : 1) != (second.quality.isEmpty ? 0 : 1) { return !first.quality.isEmpty }
            if (first.seeders ?? -1) != (second.seeders ?? -1) { return (first.seeders ?? -1) > (second.seeders ?? -1) }
            return (first.size ?? 0) > (second.size ?? 0)
        }
    }

    private var list: some View {
        List {
            if !problems.isEmpty {
                Section {
                    ForEach(problems, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section {
                ForEach(streams) { stream in
                    Button { choose(stream) } label: { row(stream) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                }
            } header: {
                Text(streams.count == 1 ? "1 stream" : "\(streams.count) streams")
            }
        }
        .foregroundStyle(.white)
        .scrollContentBackground(.hidden)
        .background(Color.black)
    }

    private func row(_ stream: StremioStream) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(StremioStore.describe(stream)).font(.headline).lineLimit(2)
            if !stream.quality.isEmpty {
                Text(stream.quality).font(.footnote).foregroundStyle(Color.amberLine)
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
                if !stream.addon.isEmpty { Text(stream.addon).lineLimit(1) }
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
            .foregroundStyle(.white)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        } else {
            VStack(spacing: 20) {
                ProgressView().controlSize(.large)
                Text("Adding to Torbox, please wait.").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Button("Cancel") {
                    work?.cancel()
                    self.adding = nil
                }
                .buttonStyle(.bordered)
            }
            .foregroundStyle(.white)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        }
    }

    private func choose(_ stream: StremioStream) {
        work?.cancel()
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
                failure = "The video could not be added."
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
            }
        }
    }
}

extension View {
    /// The title's addon streams, presented as a sheet. `play` runs after the sheet has closed.
    /// With `preferProvider`, a stream from that addon is added at once instead of listing the streams, when it has one.
    func stremioSheet(
        isPresented: Binding<Bool>, id: TitleID?, name: String, season: Int?, episode: Int?,
        preferProvider: String? = nil, play: @escaping (Video) -> Void
    ) -> some View {
        modifier(StremioSheet(
            isPresented: isPresented, id: id, name: name, season: season, episode: episode, preferProvider: preferProvider, play: play
        ))
    }
}

/// The title's addon Play button: opens the stream list when an addon is configured.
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
            .foregroundStyle(Color.onAmber)
            .tint(.amber)
            .stremioSheet(isPresented: $shows, id: id, name: name, season: season, episode: episode, play: play)
        }
    }
}
