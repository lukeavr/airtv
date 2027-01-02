import SwiftUI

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
    /// The remote for the TV in use.
    case remote
    /// The remote for another iPhone or iPad.
    case device(OtherDevice)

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
            case .remote, .device, nil: break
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

    /// Shows something else over the library, or nothing, because another device asked for it.
    func show(_ new: Watching?) {
        // When AirTV is not on screen, the player does not notice by itself that it was closed.
        switch watching {
        case .player(let session): session.close()
        case .live(let session): session.close()
        case .remote, .device, nil: break
        }
        watching = new
    }

    /// YouTube plays on its own page, so that page has to be on screen.
    func showYouTube() {
        show(nil)
        section = .youTube
        path = []
    }

    /// The system does not show the player over an open list or question.
    var canShow: Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return watching != nil || window?.rootViewController?.presentedViewController == nil
    }

    func play(_ video: Video, from position: Double? = nil) {
        let app = AppModel.shared
        let position = position ?? TitleStore.shared.start(of: video)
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
        play(video, from: card.start(of: video.id, season: season, episode: episode, AppModel.shared.positions))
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
    /// The bottom bar and the bars above it for what plays elsewhere.
    @State private var barsHeight: CGFloat = BottomBar.height + 6
    private let tv = TVModel.shared
    private let devices = OtherDevices.shared

    var body: some View {
        Group {
            if app.key.isEmpty {
                WelcomeView()
            } else {
                // Each place has its own stack. Changing the first page of one stack while it also closes a show's page can crash.
                PlaceStack(section: navigation.section ?? .library, barsHeight: barsHeight).id(navigation.section ?? .library)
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
        .fullScreenCover(item: $navigation.watching, onDismiss: closedCover) { watching in
            switch watching {
            case .player(let session): PlayerView(session: session).id(ObjectIdentifier(session))
            case .live(let session): LivePlayerView(session: session).id(ObjectIdentifier(session))
            case .remote: RemoteView(source: tv) { playHere(from: tv) }
            case .device(let device): RemoteView(source: device) { playHere(from: device) }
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
        .onChange(of: devices.remote?.sourceID) { _, id in
            if id != nil, let device = devices.remote {
                navigation.watching = .device(device)
            } else if case .device = navigation.watching {
                navigation.watching = tv.showsRemote ? .remote : nil
            }
        }
        .onAppear { SharedPlayer.shared.navigation = navigation }
        .modifier(SiteSwitches(settings: app.settings, navigation: navigation))
        .overlay {
            // A tap beside the choices of More only closes them.
            if showsMore {
                Color.clear.contentShape(.rect).ignoresSafeArea()
                    .onTapGesture { showsMore = false }
                    .accessibilityHidden(true)
            }
        }
        // Not an inset of the safe area: that does not reach the pages inside the navigation stack, so their last rows stayed under the bar.
        // The bars are measured instead, and every page gets that much room.
        .overlay(alignment: .bottom) {
            if !app.key.isEmpty {
                // The bars for what plays elsewhere have their own space below them, above the places bar.
                VStack(spacing: 0) {
                    ForEach(devices.playing, id: \.sourceID) { device in
                        PlayingBar(source: device) {
                            showsMore = false
                            devices.open(device)
                        }
                    }
                    PlayingBar(source: tv) {
                        showsMore = false
                        tv.showsRemote = true
                    }
                    if app.settings.youTube { YouTubeBar(playHere: playYouTubeHere) }
                    BottomBar(places: app.settings.places, selected: navigation.section ?? .library, showsMore: $showsMore) { section in
                        // Tapping the place already on screen goes back to its first page.
                        if section == navigation.section {
                            navigation.path = []
                        } else {
                            navigation.section = section
                            navigation.path = []
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { barsHeight = $0 }
            }
        }
        // Over the bottom bar too, so that a tap there first closes the list of a filter.
        .filterLists()
        .alert("Stream over mobile data?", isPresented: asks) {
            Button("Allow") { navigation.answer(allow: true) }
            Button("Not now", role: .cancel) { navigation.answer(allow: false) }
        } message: {
            Text("Videos can use several gigabytes. You can change this in Settings.")
        }
        .modifier(Notices(app: app, navigation: navigation))
        .darkened(navigation.isDarkened)
        .background { WindowReader() }
    }

    private func playChosenFile() {
        guard let chosenFile else { return }
        self.chosenFile = nil
        navigation.play(chosenFile.video, from: chosenFile.position)
    }

    private func closedCover() {
        tv.showsRemote = false
        devices.remote = nil
    }

    /// Moves the video to this device. The other one plays on until this one can take over at the same moment.
    private func playHere(from source: any PlaybackSource) {
        if let channel = source.channel {
            // A live channel starts here at the live moment, so there is nothing to meet.
            navigation.watching = .live(LiveSession(channel))
            closedCover()
            return source.stop()
        }
        if let file = source.youTube {
            navigation.showYouTube()
            closedCover()
            return YouTubeHere.shared.take(file, from: source)
        }
        guard let video = source.video, let state = source.state else { return }
        let isMoving = state.status == "playing"
        // Subtitles that were found or moved there carry on here.
        if state.subtitle != WebSubtitle.auto { SubtitleFinder.shared.keep(WebSubtitle(state.subtitle), for: video.id) }
        // Another iPhone or iPad has the same tracks. The TV follows the ones chosen on this device before.
        let tracks = source is OtherDevice
            ? PlayerSession.CarriedTracks(audio: state.audio, subtitle: state.subtitle, tracks: state.tracks, files: [], of: video.id) : nil
        let session = PlayerSession(
            video, from: source.livePosition + (isMoving ? MoveHere.openingTime : 0), paused: isMoving, tracks: tracks
        )
        navigation.watching = .player(session)
        closedCover()
        Task { await MoveHere.finish(session, from: source, isMoving: isMoving) }
    }

    private func playYouTubeHere() {
        navigation.showYouTube()
        YouTubeOnTV.shared.playHere(on: YouTubePage(view: SiteWeb.of(.youTube).view))
    }

    private var asks: Binding<Bool> {
        Binding(get: { navigation.asking != nil }, set: { _ in })
    }
}

/// What only has to be read. Apart from the main view, because the compiler could not work out one that long.
private struct Notices: ViewModifier {
    var app: AppModel
    @Bindable var navigation: Navigation

    func body(content: Content) -> some View {
        content
            .alert("Mobile data is off for videos", isPresented: $navigation.showsMobileDataOff) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Connect to Wi-Fi, or allow mobile data in Settings.")
            }
            .alert("Not everything was marked", isPresented: Binding(get: { app.notice != nil }, set: { if !$0 { app.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(app.notice ?? "")
            }
    }
}

/// Closes what belongs to a site when it is switched off in Settings, and tells the TV.
private struct SiteSwitches: ViewModifier {
    var settings: Settings
    var navigation: Navigation

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.youTube) { _, isOn in
                TVModel.shared.sendOnline()
                if !isOn { YouTubeOnTV.shared.switchedOff() }
                closeSites()
            }
            .onChange(of: navigation.section, initial: true) { old, new in
                if new == .youTube { YouTubeHere.shared.arrived() } else if old == .youTube { YouTubeHere.shared.left() }
            }
            .onChange(of: settings.twitchClientID) { TVModel.shared.sendOnline() }
            .onChange(of: settings.twitch) {
                closeSites()
                TVModel.shared.sendOnline()
            }
    }

    private func closeSites() {
        for site in OnlineSite.allCases where !settings.isOn(site) { SiteWeb.close(site) }
        if let section = navigation.section, !settings.places.contains(section) { navigation.leaveSettings() }
    }
}

/// One place with the pages opened from it, over its own wallpaper.
private struct PlaceStack: View {
    @Environment(Navigation.self) private var navigation
    var section: LibrarySection
    /// The room that the bars at the bottom take.
    var barsHeight: CGFloat
    @State private var openPage = OpenPage()

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack(path: $navigation.path) {
            page(section)
                .safeAreaPadding(.bottom, barsHeight)
                .navigationDestination(for: Route.self) { route in
                    destination(route).safeAreaPadding(.bottom, barsHeight)
                }
        }
        .environment(\.isOverWallpaper, true)
        .environment(\.openPage, openPage)
        .background { PlaceBackground(depth: section == .settings ? .list : .place, openPage: openPage) }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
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

    @ViewBuilder
    private func page(_ section: LibrarySection) -> some View {
        switch section {
        case .explore: ExploreView()
        case .settings: SettingsView()
        case .youTube: OnlineView(site: .youTube)
        case .twitch: OnlineView(site: .twitch)
        // Each place starts with its own search text and filters.
        default: LibraryView(section: section).id(section)
        }
    }
}
