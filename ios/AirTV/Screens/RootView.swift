import SwiftUI

/// The place shown beside the sidebar, or at the start on iPhone.
enum LibrarySection: Hashable, CaseIterable {
    case library, explore, continueWatching, recent, folders

    var title: String {
        switch self {
        case .library: "Library"
        case .explore: "Explore"
        case .continueWatching: "Continue Watching"
        case .recent: "Recently added"
        case .folders: "Folders"
        }
    }

    var symbol: String {
        switch self {
        case .library: "play.square"
        case .explore: "safari"
        case .continueWatching: "clock"
        case .recent: "text.line.first.and.arrowtriangle.forward"
        case .folders: "folder"
        }
    }
}

/// A page opened from the library.
enum Route: Hashable {
    /// A movie or show, by the ID of its card.
    case title(String)
    case folder(String)
    /// Videos with similar names, by the ID of their card.
    case collection(String)
    /// The files of a movie or show, or of one episode.
    case files(String, TitleCard.Place?)
    case section(LibrarySection)
    case explore(ExploreList)

    /// For the problem report, without any names.
    var kind: String {
        switch self {
        case .title(let id): id.hasPrefix("show") ? "show" : "movie"
        case .folder: "folder"
        case .collection: "videos"
        case .files: "files"
        case .section: "section"
        case .explore: "explore"
        }
    }
}

/// What covers the library. Going between the player and the remote changes the content without closing the cover.
enum Watching: Identifiable {
    case player(PlayerSession)
    case remote

    var id: Int { 0 }
}

/// What the screens open, and how.
@MainActor
@Observable
final class Navigation {
    var section: LibrarySection? = .library
    var path: [Route] = []
    var showsSettings = false
    var watching: Watching?
    /// A video waiting for the answer about mobile data.
    var asking: (video: Video, position: Double)?
    var showsMobileDataOff = false
    /// The card whose title is being changed.
    var matching: TitleCard?

    private static let samePlace = 30.0

    func play(_ video: Video, from position: Double? = nil) {
        let app = AppModel.shared
        let position = position ?? app.positions.start(of: video.id)
        if app.usesMobileData, UIDevice.current.userInterfaceIdiom == .phone {
            switch app.settings.mobileData {
            case .ask:
                asking = (video, position)
                return
            case .never:
                showsMobileDataOff = true
                return
            case .allow: break
            }
        }
        open(video, from: position)
    }

    /// While the TV is playing, a video goes there instead of playing on this device.
    private func open(_ video: Video, from position: Double) {
        let tv = TVModel.shared
        guard tv.isPlaying, !tv.isReconnecting, tv.step == nil else { return watching = .player(PlayerSession(video, from: position)) }
        if tv.video?.id == video.id {
            // It is on the TV already. A saved place can be a few seconds old.
            if abs(position - tv.livePosition) > Self.samePlace { tv.seek(to: position) }
            if tv.state?.status == "paused" { tv.control("play") }
            tv.showsRemote = true
            return
        }
        let session = PlayerSession(video, from: position, paused: true)
        watching = .player(session)
        tv.replace(with: session)
    }

    /// Plays one file of a title from where that title was left, even when another file was used then.
    func play(_ card: TitleCard, _ video: Video, season: Int?, episode: Int?) {
        let record = card.record(season: season, episode: episode, AppModel.shared.positions)
        play(video, from: record.map { $0.watched ? 0 : $0.position } ?? 0)
    }

    func answer(allow: Bool) {
        AppModel.shared.settings.mobileData = allow ? .allow : .never
        if allow, let asking { open(asking.video, from: asking.position) }
        asking = nil
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @State private var navigation = Navigation()
    private let tv = TVModel.shared

    var body: some View {
        Group {
            if app.key.isEmpty {
                WelcomeView()
            } else if width == .regular {
                wide
            } else {
                stack(.library)
            }
        }
        .environment(navigation)
        .tint(.amberLine)
        .task(id: app.key) { await app.refreshIfOld() }
        .sheet(isPresented: $navigation.showsSettings) { SettingsView() }
        .sheet(item: $navigation.matching) { FixTitleView(card: $0) { _ in } }
        .fullScreenCover(item: $navigation.watching, onDismiss: { tv.showsRemote = false }) { watching in
            switch watching {
            case .player(let session): PlayerView(session: session).id(ObjectIdentifier(session))
            case .remote: RemoteView(playHere: playHere)
            }
        }
        .onChange(of: navigation.path.map(\.kind)) { old, new in
            EventLog.shared.add("Pages: \(new.count < old.count ? "back to" : "opened") \(new.last ?? "the start")")
        }
        .onChange(of: tv.showsRemote) { _, shows in
            if shows {
                navigation.watching = .remote
            } else if case .remote = navigation.watching {
                navigation.watching = nil
            }
        }
        .safeAreaInset(edge: .bottom) { TVBar { tv.showsRemote = true } }
        .alert("Stream over mobile data?", isPresented: asks) {
            Button("Allow") { navigation.answer(allow: true) }
            Button("Not now", role: .cancel) { navigation.answer(allow: false) }
        } message: {
            Text("Videos can use several gigabytes. You can change this in Settings.")
        }
        .alert("Mobile data is off for videos", isPresented: $navigation.showsMobileDataOff) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Connect to Wi-Fi, or allow mobile data in Settings.")
        }
    }

    /// Moves the video back to this device. The TV plays on until this one can take over at the same moment.
    private func playHere(_ video: Video, _ position: Double) {
        let isMoving = tv.state?.status == "playing"
        let session = PlayerSession(video, from: position + (isMoving ? tv.openingTime : 0), paused: isMoving)
        navigation.watching = .player(session)
        tv.showsRemote = false
        Task { await tv.moveBack(to: session, isMoving: isMoving) }
    }

    private var asks: Binding<Bool> {
        Binding(get: { navigation.asking != nil }, set: { _ in })
    }

    private var wide: some View {
        NavigationSplitView {
            List(LibrarySection.allCases, id: \.self, selection: $navigation.section) { section in
                Label(section.title, systemImage: section.symbol)
            }
            .navigationTitle("AirTV")
            .safeAreaInset(edge: .bottom) {
                Button { navigation.showsSettings = true } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 32)
                .padding(.bottom, 12)
            }
        } detail: {
            stack(navigation.section ?? .library)
        }
        .onChange(of: navigation.section) { navigation.path = [] }
    }

    private func stack(_ section: LibrarySection) -> some View {
        NavigationStack(path: $navigation.path) {
            page(section)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .title(let id): TitleView(id: id).id(id)
                    case .folder(let id): FolderView(id: id)
                    case .collection(let id): CollectionView(id: id)
                    case .files(let id, let place): FilesView(id: id, place: place)
                    case .section(let section): page(section)
                    case .explore(let list): ExploreListView(list: list)
                    }
                }
        }
    }

    @ViewBuilder
    private func page(_ section: LibrarySection) -> some View {
        if section == .explore { ExploreView() } else { LibraryView(section: section) }
    }
}
