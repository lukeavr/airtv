import SwiftUI

/// The places of the app, along the bottom bar.
enum LibrarySection: Hashable, CaseIterable {
    case library, explore, continueWatching, recent, folders, settings

    var title: String {
        switch self {
        case .library: "Library"
        case .explore: "Explore"
        case .continueWatching: "Continue Watching"
        case .recent: "Recently added"
        case .folders: "Folders"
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

    /// For the problem report, without any names.
    var kind: String {
        switch self {
        case .title(let id): id.hasPrefix("show") ? "show" : "movie"
        case .folder: "folder"
        case .collection: "videos"
        case .section: "section"
        case .explore: "explore"
        case .upNext: "up next"
        }
    }
}

/// What covers the library. Going between the player and the remote changes the content without closing the cover.
enum Watching: Identifiable {
    case player(PlayerSession)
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
    var watching: Watching?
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
    private let tv = TVModel.shared

    var body: some View {
        Group {
            if app.key.isEmpty {
                WelcomeView()
            } else {
                // Each place has its own stack. Changing the first page of one stack while it also closes a show's page can crash.
                stack(navigation.section ?? .library).id(navigation.section ?? .library)
            }
        }
        .environment(navigation)
        .tint(.amberLine)
        .task(id: app.key) { await app.refreshIfOld() }
        .task { await tv.check() }
        .sheet(item: $navigation.matching) { FixTitleView(card: $0) { _ in }.darkened(navigation.isDarkened) }
        .sheet(item: $navigation.files, onDismiss: playChosenFile) { choice in
            FilesView(id: choice.card, place: choice.place) { video, position in
                chosenFile = (video, position)
                navigation.files = nil
            }
            .darkened(navigation.isDarkened)
        }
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
        .safeAreaInset(edge: .bottom) {
            if !app.key.isEmpty {
                // The TV bar has its own space below it, above the places bar.
                VStack(spacing: 0) {
                    TVBar { tv.showsRemote = true }
                    BottomBar(selected: navigation.section ?? .library) { section in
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

    private var asks: Binding<Bool> {
        Binding(get: { navigation.asking != nil }, set: { _ in })
    }

    private func stack(_ section: LibrarySection) -> some View {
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
                    }
                }
        }
    }

    @ViewBuilder
    private func page(_ section: LibrarySection) -> some View {
        switch section {
        case .explore: ExploreView()
        case .settings: SettingsView()
        // Each place starts with its own search text and filters.
        default: LibraryView(section: section).id(section)
        }
    }
}

/// The places of the app, always along the bottom on both the iPad and the iPhone.
private struct BottomBar: View {
    var selected: LibrarySection
    var select: (LibrarySection) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(LibrarySection.allCases, id: \.self) { section in
                Button { select(section) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .frame(height: 22)
                        Text(section.barTitle)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(section == selected ? Color.amberLine : .primary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.title)
                .accessibilityAddTraits(section == selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 62)
        .frame(maxWidth: 560)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

/// The search field on the iPhone, just above the bottom bar. The iPad keeps the system search field under the title.
private struct BottomSearch: ViewModifier {
    @Binding var text: String
    var prompt: String
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        if width == .compact {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                SearchBar(text: $text, prompt: prompt)
            }
        } else {
            content.searchable(text: $text, prompt: prompt).autocorrectionDisabled()
        }
    }
}

extension View {
    /// Puts the search field above the bottom bar on the iPhone, and under the navigation title on the iPad.
    func bottomSearch(_ text: Binding<String>, prompt: String) -> some View { modifier(BottomSearch(text: text, prompt: prompt)) }
}

/// A search field in the same glass as the bottom bar.
private struct SearchBar: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .frame(maxWidth: 560)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
