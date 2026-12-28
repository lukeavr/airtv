import SwiftUI
import WebKit

/// Tries what a YouTube page in AirTV would need, before any such page is made. Settings, YouTube test.
struct YouTubeTestPage: View {
    @State private var link = ""
    @State private var opened: String?
    @State private var isOpening = false
    @State private var remote: YouTubeRemote?
    private let tv = TVModel.shared

    var body: some View {
        CardForm {
            Section {
                TextField("Link to a video or live", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                PasteButton(payloadType: String.self) { if let first = $0.first { link = first } }
                if !link.isEmpty, video == nil { Text("AirTV cannot read this link.").foregroundStyle(.red) }
            } header: {
                Text("What to play")
            } footer: {
                Text("In the YouTube app, tap Share and Copy link, and paste it here.")
            }
            Section {
                if let paired = tv.paired {
                    LabeledContent("TV", value: tv.name)
                    Button(paired.isAppleTV ? "Open with a link" : "Open, way 1") { open(.first) }.disabled(video == nil || isOpening)
                    if !paired.isAppleTV { Button("Open, way 2") { open(.second) }.disabled(video == nil || isOpening) }
                    Button("Open YouTube only") { open(.appOnly) }.disabled(isOpening)
                    if let opened { Text(opened) }
                } else {
                    Text("Add a TV in Settings, under TV.")
                }
            } header: {
                Text("1. Open on the TV")
            } footer: {
                Text("Switch the TV on first. To try your other TV, choose it with the TV button in the Library.")
            }
            if let remote { YouTubeRemoteSection(remote: remote, video: video) }
            Section {
                NavigationLink("Play on this device") { YouTubePlayerPage(video: video, remote: remote) }.disabled(video == nil)
            } header: {
                Text("3. Player in AirTV")
            } footer: {
                Text("Shows whether YouTube lets you sign in here, and whether Premium then takes the adverts away.")
            }
        }
        .onChange(of: tv.paired?.id, initial: true) { _, id in
            // This also runs when the player page closes. The connection stays open then.
            guard remote == nil || id != shownTV else { return }
            (shownTV, opened) = (id, nil)
            remote?.disconnect()
            remote = id.map { YouTubeRemote(tv: $0) }
        }
    }

    @State private var shownTV: String?
    private var video: YouTubeVideo? { YouTubeVideo(link) }

    private func open(_ way: TVModel.YouTubeWay) {
        (isOpening, opened) = (true, nil)
        Task {
            opened = await tv.openYouTube(video, way) ?? "The TV accepted it. Check what it shows."
            isOpening = false
        }
    }
}

/// Pause, skip and place, through YouTube's own remote connection.
private struct YouTubeRemoteSection: View {
    var remote: YouTubeRemote
    var video: YouTubeVideo?
    @State private var code = ""
    @State private var start = ""
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        Section {
            if !remote.isPaired {
                TextField("TV code", text: $code).keyboardType(.numberPad)
                Button("Pair") {
                    run("pair") {
                        try await remote.pair(code: code)
                        code = ""
                        try await remote.connect()
                    }
                }
                .disabled(code.filter(\.isNumber).count < 6)
            } else if !remote.isConnected {
                Button("Connect") { run("connect") { try await remote.connect() } }
                Button("Forget this pairing", role: .destructive) { remote.forget() }
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    LabeledContent(status, value: place(at: time.date))
                }
                TextField("Start at, in seconds", text: $start).keyboardType(.numberPad)
                Button("Play the link here") {
                    guard var video else { return }
                    if let seconds = Int(start) { video.start = seconds }
                    run("play") { try await remote.play(video) }
                }
                .disabled(video == nil)
                Button("Pause") { run("pause") { try await remote.pause() } }
                Button("Play") { run("resume") { try await remote.resume() } }
                Button("Back 10 seconds") { skip(-10) }
                Button("Forward 30 seconds") { skip(30) }
                Button("Disconnect") { remote.disconnect() }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("2. Remote control")
        } footer: {
            Text("The code is in YouTube on the TV, in Settings, under Link with TV code.")
        }
        .disabled(isBusy)
    }

    private var status: String {
        switch remote.state.status {
        case .stopped: "Nothing playing"
        case .loading: "Loading"
        case .playing: "Playing"
        case .paused: "Paused"
        case .advert: "Advert"
        }
    }

    private func place(at now: Date) -> String {
        guard remote.state.video != nil else { return "" }
        let format = Duration.TimeFormatStyle(pattern: .hourMinuteSecond)
        let position = Duration.seconds(remote.position(at: now).rounded()).formatted(format)
        return remote.state.duration > 0 ? "\(position) of \(Duration.seconds(remote.state.duration.rounded()).formatted(format))" : position
    }

    private func skip(_ seconds: Double) { run("skip") { try await remote.seek(to: remote.position(at: .now) + seconds) } }

    private func run(_ name: String, _ action: @escaping () async throws -> Void) {
        (isBusy, problem) = (true, nil)
        Task {
            do {
                try await action()
                EventLog.shared.add("YouTube on the TV: \(name) sent")
            } catch {
                let reason = (error as? YouTubeRemote.Problem)?.summary ?? "no answer"
                EventLog.shared.add("YouTube on the TV: \(name) failed, \(reason)")
                problem = "That did not work: \(reason)."
            }
            isBusy = false
        }
    }
}

/// YouTube's embedded player, loaded as a page of its own so that a sign-in to YouTube can count for it.
private struct YouTubePlayerPage: View {
    var video: YouTubeVideo?
    var remote: YouTubeRemote?
    @State private var web = YouTubeWeb()
    @State private var showsSignIn = false
    @State private var result: String?

    var body: some View {
        VStack(spacing: 20) {
            YouTubeWebView(view: web.player).aspectRatio(16 / 9, contentMode: .fit)
            Button("Sign in to YouTube") { showsSignIn = true }
            Button("Carry on on the TV") { handOver() }.disabled(remote?.isConnected != true)
            Text(result ?? (remote?.isConnected == true ? "Play a little first, then carry on on the TV." : "To carry on on the TV, connect the remote control on the page before this."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .buttonStyle(.bordered)
        .pageBackground()
        .navigationTitle("Player in AirTV")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let video { web.load(video) } }
        .onDisappear { web.stop() }
        .sheet(isPresented: $showsSignIn, onDismiss: { if let video { web.load(video) } }) {
            NavigationStack {
                YouTubeWebView(view: web.site)
                    .navigationTitle("YouTube")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsSignIn = false } } }
            }
            .onAppear { web.openSite() }
        }
    }

    private func handOver() {
        guard let video, let remote else { return }
        Task {
            guard let position = await web.pause() else {
                result = "AirTV could not read the place in the video."
                return
            }
            do {
                try await remote.play(YouTubeVideo(id: video.id, start: Int(position)))
                result = "Sent to the TV at \(Int(position)) seconds."
            } catch {
                result = "The TV did not take it: \((error as? YouTubeRemote.Problem)?.summary ?? "no answer")."
            }
        }
    }
}

@MainActor
private final class YouTubeWeb {

    /// YouTube refuses a player that does not say which app it is in. For an app, that is its ID as an address.
    private static let origin = "https://app.airtv.ios"

    private(set) lazy var player: WKWebView = {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        return WKWebView(frame: .zero, configuration: settings)
    }()

    /// For signing in. It has the same cookies as the player.
    private(set) lazy var site = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())

    func load(_ video: YouTubeVideo) {
        guard let url = URL(string: "https://www.youtube.com/embed/\(video.id)?playsinline=1&start=\(video.start)") else { return }
        var request = URLRequest(url: url)
        request.setValue(Self.origin, forHTTPHeaderField: "Referer")
        player.load(request)
    }

    func openSite() {
        guard site.url == nil, let url = URL(string: "https://m.youtube.com/") else { return }
        site.load(URLRequest(url: url))
    }

    /// Pauses the player and returns its place in seconds.
    func pause() async -> Double? {
        let script = "(() => { const v = document.querySelector('video'); if (!v) return -1; v.pause(); return v.currentTime; })()"
        guard let place = try? await player.evaluateJavaScript(script) as? Double, place >= 0 else { return nil }
        return place
    }

    func stop() { player.pauseAllMediaPlayback(completionHandler: nil) }
}

private struct YouTubeWebView: UIViewRepresentable {
    var view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
