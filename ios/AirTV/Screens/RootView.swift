import SwiftUI

/// The places of the app. The bottom bar has the first three, and More opens the others.
enum LibrarySection: Hashable, CaseIterable {
    case library, explore, continueWatching, recent, folders, online, settings

    var title: String {
        switch self {
        case .library: "Library"
        case .explore: "Explore"
        case .continueWatching: "Continue Watching"
        case .recent: "Recently added"
        case .folders: "Folders"
        case .online: "Online"
        case .settings: "Settings"
        }
    }

    /// The short name used under the bottom bar's icon.
    var barTitle: String {
        switch self {
        case .continueWatching: "Watching"
        case .recent: "Recent"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .library: "play.square"
        case .explore: "safari"
        case .continueWatching: "clock"
        case .recent: "text.line.first.and.arrowtriangle.forward"
        case .folders: "folder"
        case .online: "play.tv"
        case .settings: "slider.horizontal.3"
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
    case section(LibrarySection)
    case explore(ExploreList)
    /// What Trakt answered for Up Next.
    case upNext
    case settings(SettingsPage)

    /// For the problem report, without any names.
    var kind: String {
        switch self {
        case .title(let id): id.hasPrefix("show") ? "show" : "movie"
        case .folder: "folder"
        case .collection: "videos"
        case .section: "section"
        case .explore: "explore"
        case .upNext: "up next"
        case .settings: "settings"
        }
    }
}

/// What covers the library. Going between the player and the remote changes the content without closing the cover.
enum Watching: Identifiable {
    case player(PlayerSession)
    case live(LiveSession)
    case remote

    var id: Int { 0 }
}

/// The TorBox files to choose from: all of a title, or those of one episode.
struct FilesChoice: Identifiable, Equatable {
    var card: String
    var place: TitleCard.Place?

    var id: String { "\(card) \(place.map { "\($0.season) \($0.episode)" } ?? "")" }
}

/// What the screens open, and how.
@MainActor
@Observable
final class Navigation {
    var section: LibrarySection? = .library
    var path: [Route] = []
    /// Kept as a property for the rows that open Settings. It is a place in the bottom bar now.
    var showsSettings: Bool {
        get { section == .settings }
        set {
            guard newValue else { return }
            section = .settings
            path = []
        }
    }
    var watching: Watching? {
        didSet {
            switch watching {
            case .player, .live: SiteWeb.pauseAll()
            case .remote, nil: break
            }
        }
    }
    /// A video waiting for the answer about mobile data.
    var asking: (video: Video, position: Double)?
    var showsMobileDataOff = false
    /// The card whose title is being changed.
    var matching: TitleCard?
    /// The TorBox files shown over the page.
    var files: FilesChoice?

    /// A movie's or show's page is dark in light mode too. So is everything around it and everything that opens from it.
    var isDarkened: Bool {
        guard case .title(let id) = path.last else { return false }
        // Without its title, the page is only a message, in the device's own colours.
        return TitleStore.shared.card(id) != nil
    }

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

    /// The TV is playing something, in AirTV or in YouTube, that a new choice replaces.
    private var isTVBusy: Bool {
        let tv = TVModel.shared
        return (tv.isPlaying && !tv.isReconnecting || YouTubeOnTV.shared.isPlaying) && tv.step == nil
    }

    /// Plays a live channel. While the TV is playing, the channel goes there, as a video does.
    func open(_ channel: TwitchChannel) {
        // The site can name the same channel twice for one tap.
        if case .live(let now) = watching, now.channel == channel { return }
        let tv = TVModel.shared
        guard isTVBusy else { return watching = .live(LiveSession(channel)) }
        if tv.channel == channel {
            if tv.state?.status == "paused" { tv.control("live") }
            tv.showsRemote = true
            return
        }
        let session = LiveSession(channel, paused: true)
        watching = .live(session)
        tv.replace(with: session)
    }

    /// While the TV is playing, a video goes there instead of playing on this device.
    private func open(_ video: Video, from position: Double) {
        let tv = TVModel.shared
        guard isTVBusy else { return watching = .player(PlayerSession(video, from: position)) }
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
        play(video, from: card.start(season: season, episode: episode, AppModel.shared.positions))
    }

    func answer(allow: Bool) {
        AppModel.shared.settings.mobileData = allow ? .allow : .never
        if allow, let asking { open(asking.video, from: asking.position) }
        asking = nil
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var navigation = Navigation()
    /// The file chosen from the TorBox list, which plays once the list has closed. The system refuses it before that.
    @State private var chosenFile: (video: Video, position: Double)?
    /// Whether the choices of More are open, above the bottom bar.
    @State private var showsMore = false
    private let tv = TVModel.shared

    var body: some View {
        Group {
            if app.key.isEmpty {
                WelcomeView()
            } else {
                // Each place has its own stack. Changing the first page of one stack while it also closes a show's page can crash.
                PlaceStack(section: navigation.section ?? .library).id(navigation.section ?? .library)
            }
        }
        .environment(navigation)
        .tint(.accentLine)
        .task(id: app.key) { await app.refreshIfOld() }
        .task { await tv.check() }
        .sheet(item: $navigation.matching) { FixTitleView(card: $0) { _ in }.sheetLook(isDark: navigation.isDarkened) }
        .sheet(item: $navigation.files, onDismiss: playChosenFile) { choice in
            FilesView(id: choice.card, place: choice.place) { video, position in
                chosenFile = (video, position)
                navigation.files = nil
            }
            .sheetLook(isDark: navigation.isDarkened)
        }
        .fullScreenCover(item: $navigation.watching, onDismiss: { tv.showsRemote = false }) { watching in
            switch watching {
            case .player(let session): PlayerView(session: session).id(ObjectIdentifier(session))
            case .live(let session): LivePlayerView(session: session).id(ObjectIdentifier(session))
            case .remote: RemoteView(playHere: playHere, playChannelHere: playHere)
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
        .overlay {
            // A tap beside the choices of More only closes them.
            if showsMore {
                Color.clear.contentShape(.rect).ignoresSafeArea()
                    .onTapGesture { showsMore = false }
                    .accessibilityHidden(true)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !app.key.isEmpty {
                // The TV bar has its own space below it, above the places bar.
                VStack(spacing: 0) {
                    TVBar {
                        showsMore = false
                        tv.showsRemote = true
                    }
                    YouTubeBar(playHere: playYouTubeHere)
                    BottomBar(selected: navigation.section ?? .library, showsMore: $showsMore) { section in
                        // Tapping the place already on screen goes back to its first page.
                        if section == navigation.section {
                            navigation.path = []
                        } else {
                            navigation.section = section
                            navigation.path = []
                        }
                    }
                }
            }
        }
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
        .darkened(navigation.isDarkened)
        .background { WindowReader() }
    }

    private func playChosenFile() {
        guard let chosenFile else { return }
        self.chosenFile = nil
        navigation.play(chosenFile.video, from: chosenFile.position)
    }

    /// Moves the video back to this device. The TV plays on until this one can take over at the same moment.
    private func playHere(_ video: Video, _ position: Double) {
        let isMoving = tv.state?.status == "playing"
        // Subtitles that were found or moved on the TV carry on here.
        if let subtitle = tv.state?.subtitle, subtitle != WebSubtitle.auto { SubtitleFinder.shared.keep(WebSubtitle(subtitle), for: video.id) }
        let session = PlayerSession(video, from: position + (isMoving ? tv.openingTime : 0), paused: isMoving)
        navigation.watching = .player(session)
        tv.showsRemote = false
        Task { await tv.moveBack(to: session, isMoving: isMoving) }
    }

    /// A live channel starts here at the live moment, so the TV does not have to be met.
    private func playHere(_ channel: TwitchChannel) {
        tv.stop()
        navigation.watching = .live(LiveSession(channel))
    }

    /// YouTube plays on its own page, so that page has to be on screen.
    private func playYouTubeHere() {
        UserDefaults.standard.set(OnlineSite.youTube.rawValue, forKey: "onlineSite")
        navigation.section = .online
        navigation.path = []
        YouTubeOnTV.shared.playHere(on: YouTubePage(view: SiteWeb.of(.youTube).view))
    }

    private var asks: Binding<Bool> {
        Binding(get: { navigation.asking != nil }, set: { _ in })
    }
}

/// One place with the pages opened from it, over its own wallpaper.
private struct PlaceStack: View {
    @Environment(Navigation.self) private var navigation
    var section: LibrarySection
    @State private var openPage = OpenPage()

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack(path: $navigation.path) {
            page(section)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .title(let id): TitleView(id: id).id(id)
                    case .folder(let id): FolderView(id: id)
                    case .collection(let id): CollectionView(id: id)
                    case .section(let section): page(section)
                    case .explore(let list): ExploreListView(list: list)
                    case .upNext: UpNextView()
                    case .settings(let page): SettingsPageView(page: page)
                    }
                }
        }
        .environment(\.isOverWallpaper, true)
        .environment(\.openPage, openPage)
        .background { PlaceBackground(depth: section == .settings ? .list : .place, openPage: openPage) }
    }

    @ViewBuilder
    private func page(_ section: LibrarySection) -> some View {
        switch section {
        case .explore: ExploreView()
        case .settings: SettingsView()
        case .online: OnlineView()
        // Each place starts with its own search text and filters.
        default: LibraryView(section: section).id(section)
        }
    }
}
