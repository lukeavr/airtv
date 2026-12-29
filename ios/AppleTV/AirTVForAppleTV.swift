import SwiftUI

/// AirTV for Apple TV. It shares its library, player and rules with the iPad and iPhone app, and looks and works like AirTV on an LG TV.
@main
struct TVApp: App {
    @Environment(\.scenePhase) private var phase

    init() { CrashNote.start() }

    var body: some Scene {
        WindowGroup {
            ProfileRoot()
                .environment(TVNavigation.shared)
                .preferredColorScheme(.dark)
                .foregroundStyle(Color.words)
                .onAppear { Self.arrive() }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { Self.arrive() }
            if phase == .background { Self.leave() }
        }
    }

    @MainActor private static func arrive() {
        TVModel.shared.listen()
        TraktStore.shared.returned()
        #if DEBUG
        // The player's test in a simulator: takes the library of the stand-in for TorBox, and plays its first video.
        if ProcessInfo.processInfo.environment["AIRTV_PLAYS"] != nil { return playSample() }
        #endif
        Task { await AppModel.shared.refreshIfOld() }
    }

    #if DEBUG
    @MainActor private static var hasPlayedSample = false

    @MainActor private static func playSample() {
        guard !hasPlayedSample else { return }
        hasPlayedSample = true
        Task {
            try? await AppModel.shared.useKey("sample-box-pass")
            let videos = AppModel.shared.library.videos.values.sorted { $0.id.description < $1.id.description }
            guard videos.count > 1 else { return print("Event: no sample") }
            let playback = TVPlayback.shared
            // Chosen on the Apple TV, with subtitles, a pause and a skip.
            playback.play(videos[0], from: 0)
            await watchSample("chosen here", 8)
            if let subtitles = playback.session?.subtitleTracks.first { playback.session?.chooseSubtitles(subtitles) }
            await watchSample("with subtitles", 4)
            playback.control("pause", number: nil, text: nil)
            await watchSample("paused", 2)
            playback.control("play", number: nil, text: nil)
            playback.control("seek", number: 2, text: nil)
            await watchSample("after a skip", 4)
            // Handed over by an iPad, while the first one plays, and again after stopping.
            let handoff = Message.Handoff(file: videos[1].id.description, link: "", title: "Sample", position: 3, duration: 60, deviceName: "iPad")
            playback.open(handoff)
            await watchSample("handed over", 8)
            playback.stop()
            await watchSample("stopped", 2)
            playback.open(handoff)
            await watchSample("handed over again", 6)
            print("Event: sample finished")
        }
    }

    @MainActor private static func watchSample(_ name: String, _ seconds: Int) async {
        for _ in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            let state = PlayerModel.shared.state
            print("Event: \(name), position \(state.position), \(TVPlayback.shared.state.status), \(state.failure ?? "no failure")")
        }
    }
    #endif

    /// tvOS stops the app a moment after it has left the screen. The position is saved and the paired devices are told before that.
    @MainActor private static func leave() {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        TVPlayback.shared.stop()
        TVModel.shared.stopListening()
        Task {
            try? await Task.sleep(for: .seconds(1))
            UIApplication.shared.endBackgroundTask(task)
        }
    }
}

/// The pages of the profile on the screen. Another profile starts with pages of its own, so nothing of the last one stays in them.
private struct ProfileRoot: View {
    private let homes = Homes.shared

    @Environment(TVNavigation.self) private var navigation
    private let playback = TVPlayback.shared

    var body: some View {
        let app = homes.current.app
        RootScreen().environment(app).id(homes.current.id)
            .pairingCode()
            // It stays while the profile changes, because a video that is handed over changes the profile and opens the player at once.
            .fullScreenCover(isPresented: Binding(get: { playback.isOpen }, set: { if !$0, playback.isOpen { playback.stop() } })) {
                PlayerScreen().environment(app).environment(navigation).preferredColorScheme(.dark).foregroundStyle(Color.words).pairingCode()
            }
    }
}

/// Pages that open from the first one.
enum Page: Hashable {
    /// Everything, one kind, or what is neither a movie nor a show.
    case all(Guess.Kind?), others
    case title(String)
    case explore, search, providers, settings, addons, twitch, twitchSettings, crash
    case list(ExploreList)
    /// The files of a movie, a show or one episode.
    case files(String, TitleCard.Place?)
    /// What the addons have for a title or an episode.
    case streams(StremioChoice)
}

@MainActor
@Observable
final class TVNavigation {
    static let shared = TVNavigation()

    var path: [Page] = []
    /// Takes the place of the pages. With more than one profile, AirTV asks who is watching each time it starts. Coming back to it while it is
    /// still running does not ask again.
    var people: People? = TVModel.shared.profiles.count > 1 ? .who : nil
    /// One line at the bottom of the screen, for a few seconds.
    private(set) var note: String?
    @ObservationIgnored private var noteWork: Task<Void, Never>?

    func open(_ page: Page) { path.append(page) }

    func say(_ text: String) {
        note = text
        noteWork?.cancel()
        noteWork = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { note = nil }
        }
    }

    /// Plays the usual file of a movie or an episode from where any of its files was left.
    func play(_ card: TitleCard, season: Int? = nil, episode: Int? = nil) {
        let positions = AppModel.shared.positions
        guard let video = card.version(season: season, episode: episode, positions) else { return }
        TVPlayback.shared.play(video, from: card.start(of: video.id, season: season, episode: episode, positions))
    }
}

struct RootScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TVNavigation.self) private var navigation
    private let hub = TVModel.shared
    private let playback = TVPlayback.shared

    var body: some View {
        @Bindable var navigation = navigation
        ZStack {
            if let people = navigation.people {
                PeopleScreen(start: people)
            } else if app.hasLibrary, !app.key.isEmpty {
                NavigationStack(path: $navigation.path) {
                    HomeScreen().navigationDestination(for: Page.self) { page in
                        switch page {
                        case .all(let kind): AllScreen(kind: kind)
                        case .others: AllScreen(kind: nil, othersOnly: true)
                        case .title(let id): TitleScreen(id: id).id(id)
                        case .explore: ExploreScreen()
                        case .search: SearchScreen()
                        case .providers: ProvidersScreen()
                        case .settings: SettingsScreen()
                        case .addons: AddonsScreen()
                        case .twitch: TwitchScreen()
                        case .twitchSettings: TwitchSettingsScreen()
                        case .crash: CrashScreen()
                        case .list(let list): ExploreListScreen(list: list)
                        case .files(let id, let place): FilesScreen(id: id, place: place)
                        case .streams(let choice):
                            StreamsScreen(choice: choice) { video in
                                if case .streams = navigation.path.last { navigation.path.removeLast() }
                                playback.play(video)
                            }
                            .pageLook()
                        }
                    }
                }
            } else {
                ReadyScreen()
            }
        }
        .overlay(alignment: .bottom) { NoteLine(text: navigation.note) }
        .onChange(of: app.hasLibrary) { _, has in if !has { navigation.path = [] } }
    }
}

/// What shows until a device has been paired and the library has arrived.
private struct ReadyScreen: View {
    @Environment(AppModel.self) private var app
    private let hub = TVModel.shared
    /// The name to look for while linking a device. Nil when there is nothing to choose.
    private var profile: String? { hub.profiles.count > 1 ? hub.active?.name : nil }

    private var title: String {
        if hub.hasDevices { return "Ready to play" }
        return profile.map { "Link an iPad or iPhone to \($0)" } ?? "Add this Apple TV on your iPad or iPhone"
    }

    private var help: String {
        if hub.hasDevices { return "Start a video on your iPad or iPhone, then tap the TV icon." }
        let choice = profile.map { "Then choose \($0) there. " } ?? ""
        return "Open AirTV there, go to Settings, TV, and add \(hub.name). \(choice)Both have to be on the same Wi-Fi network."
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack(spacing: 36) {
                Text("AirTV").font(.system(size: 42, weight: .bold))
                Spacer()
                Text(hub.name).font(.system(size: 32)).foregroundStyle(Color.quiet)
                ProfileButton()
            }
            Spacer()
            VStack(alignment: .leading, spacing: 15) {
                Text(title).font(.system(size: 78, weight: .bold))
                Text(help).font(.system(size: 38)).foregroundStyle(Color.quiet)
                if app.isRefreshing { ProgressView("Loading your library").padding(.top, 40) }
                if let problem = hub.problem ?? app.problems.first ?? (app.needsNewKey ? "TorBox refused the key. Connect your iPad or iPhone once more." : nil) {
                    Text(problem).font(.system(size: 32)).foregroundStyle(Color.quiet).padding(.top, 40)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { Wallpaper() }
    }
}

private struct NoteLine: View {
    var text: String?

    var body: some View {
        ZStack {
            if let text {
                Text(text).font(.system(size: 32, weight: .semibold)).multilineTextAlignment(.center).padding(.horizontal, 48).padding(.vertical, 24)
                    .glassEffect(.regular, in: .capsule).frame(maxWidth: 1500).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: text)
    }
}

/// Shows the code to enter on the device that is being paired, over everything else.
private struct PairingCode: ViewModifier {
    private let hub = TVModel.shared

    func body(content: Content) -> some View {
        content.disabled(hub.code != nil).overlay {
            if let code = hub.code {
                VStack(spacing: 60) {
                    Text("Enter this code on your iPad or iPhone").font(.system(size: 72, weight: .bold))
                    HStack(spacing: 60) {
                        ForEach([0, 3], id: \.self) { start in
                            HStack(spacing: 21) {
                                ForEach(Array(code.dropFirst(start).prefix(3).enumerated()), id: \.offset) { digit in
                                    Text(String(digit.element)).font(.system(size: 96, weight: .semibold)).frame(width: 138, height: 174)
                                        .background(Color.card, in: .rect(cornerRadius: 36))
                                }
                            }
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(code.map(String.init).joined(separator: " "))
                    Text("You only need to do this once for each device.").font(.system(size: 38)).foregroundStyle(Color.quiet)
                    Button("Cancel") { hub.cancelPairing() }.buttonStyle(PillButton())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Color.base.ignoresSafeArea() }
                .onExitCommand { hub.cancelPairing() }
            }
        }
    }
}

extension View {
    fileprivate func pairingCode() -> some View { modifier(PairingCode()) }
}
