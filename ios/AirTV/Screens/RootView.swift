import SwiftUI

/// The place shown beside the sidebar, or at the start on iPhone.
enum LibrarySection: Hashable, CaseIterable {
    case library, continueWatching, recent

    var title: String {
        switch self {
        case .library: "Library"
        case .continueWatching: "Continue Watching"
        case .recent: "Recently added"
        }
    }

    var symbol: String {
        switch self {
        case .library: "play.square"
        case .continueWatching: "clock"
        case .recent: "text.line.first.and.arrowtriangle.forward"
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
    var path: [String] = []
    var showsSettings = false
    var watching: Watching?
    /// A video waiting for the answer about mobile data.
    var asking: (video: Video, position: Double)?
    var showsMobileDataOff = false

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
        watching = .player(PlayerSession(video, from: position))
    }

    func answer(allow: Bool) {
        AppModel.shared.settings.mobileData = allow ? .allow : .never
        if allow, let asking { watching = .player(PlayerSession(asking.video, from: asking.position)) }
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
        .fullScreenCover(item: $navigation.watching, onDismiss: { tv.showsRemote = false }) { watching in
            switch watching {
            case .player(let session): PlayerView(session: session).id(ObjectIdentifier(session))
            case .remote: RemoteView(playHere: playHere)
            }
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

    /// Moves the video back to this device. The TV stops once it plays here.
    private func playHere(_ video: Video, _ position: Double) {
        let session = PlayerSession(video, from: position + (tv.state?.status == "playing" ? Self.openingTime : 0))
        navigation.watching = .player(session)
        tv.showsRemote = false
        Task {
            while session.phase == .opening { try? await Task.sleep(for: .milliseconds(100)) }
            if session.phase == .playing { tv.stop() }
        }
    }

    /// About how long a video takes to open here, during which the TV plays on.
    private static let openingTime = 4.0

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
            LibraryView(section: section)
                .navigationDestination(for: String.self) { FolderView(id: $0) }
        }
    }
}
