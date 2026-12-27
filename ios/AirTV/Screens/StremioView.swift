import SwiftUI
import UIKit

/// What a title's addon Play button opens: the streams the addons offer, and the wait while a chosen one is added to TorBox.
struct StremioView: View {
    /// What to look streams up for.
    var id: TitleID
    var name: String
    var season: Int?
    var episode: Int?
    /// Plays the video once it has been added to TorBox.
    var play: (Video) -> Void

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
            .navigationTitle(askedSeason.map { "\(name) S\($0) E\(askedEpisode ?? 1)" } ?? name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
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
            streams = found.streams.sorted { first, second in
                if (first.quality.isEmpty ? 0 : 1) != (second.quality.isEmpty ? 0 : 1) { return !first.quality.isEmpty }
                if (first.seeders ?? -1) != (second.seeders ?? -1) { return (first.seeders ?? -1) > (second.seeders ?? -1) }
                return (first.size ?? 0) > (second.size ?? 0)
            }
            problems = found.problems
            isLooking = false
        }
        .onDisappear { work?.cancel() }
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
                }
            } header: {
                Text(streams.count == 1 ? "1 stream" : "\(streams.count) streams")
            }
        }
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
            .foregroundStyle(.primary)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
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
            .foregroundStyle(.primary)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
        }
    }

    private func choose(_ stream: StremioStream) {
        work?.cancel()
        adding = stream
        failure = nil
        work = Task {
            do {
                let video = try await stremio.addPlayable(stream, titleName: name)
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
                StremioView(id: id, name: name, season: season, episode: episode) { video in
                    pending = video
                    isPresented = false
                }
                .stremioAppearance()
            }
        }
    }
}

private extension View {
    /// The stream sheet follows the device's light or dark mode, not the dark mode a title page sets for its artwork.
    func stremioAppearance() -> some View {
        modifier(StremioAppearance())
    }
}

private struct StremioAppearance: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, deviceScheme)
    }

    /// The device's own mode, read from the window, because the environment can be fixed to dark by the presenter.
    private var deviceScheme: ColorScheme {
        let style = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.traitCollection.userInterfaceStyle
        return style == .dark ? .dark : .light
    }
}

extension View {
    /// The title's addon streams, presented as a sheet. `play` runs after the sheet has closed.
    func stremioSheet(isPresented: Binding<Bool>, id: TitleID?, name: String, season: Int?, episode: Int?, play: @escaping (Video) -> Void) -> some View {
        modifier(StremioSheet(isPresented: isPresented, id: id, name: name, season: season, episode: episode, play: play))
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
