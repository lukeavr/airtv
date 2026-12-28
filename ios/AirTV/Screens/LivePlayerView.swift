import SwiftUI

/// Shows a live channel, with the few controls that a live stream has.
struct LivePlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State var session: LiveSession
    @State private var showsControls = true
    @State private var showsPlayOn = false
    @State private var hiding: Task<Void, Never>?
    private let player = PlayerModel.shared
    private let tv = TVModel.shared

    var body: some View {
        ZStack {
            Color.black
            PlayerSurface().opacity(session.phase == .playing ? 1 : 0)
            Color.clear.contentShape(.rect).onTapGesture {
                showsControls.toggle()
                hideSoon()
            }
            .accessibilityHidden(true)
            status
        }
        .ignoresSafeArea()
        .overlay { if isShowingControls { controls.transition(.opacity) } }
        .overlay(alignment: .top) {
            HandoffLine(tryAgain: { tv.handOff(session) }).padding(.top, 84)
        }
        .animation(.easeOut(duration: 0.2), value: isShowingControls)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
        .darkened()
        .tint(.accentFill)
        .onAppear {
            session.begin()
            hideSoon()
        }
        .onDisappear {
            if !session.isOnTV { tv.cancelHandoff() }
            session.close()
        }
        .onChange(of: scene) { _, phase in
            if phase == .background { session.leftApp() }
            if phase == .active { session.returned() }
        }
        .onChange(of: session.phase) { hideSoon() }
    }

    private var isShowingControls: Bool { showsControls || showsPlayOn || session.phase != .playing || player.state.paused }

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .failed(let text): message(text)
        case .ended: message("The stream has ended.")
        case .opening, .playing: if session.isWaiting { ProgressView().controlSize(.large).tint(.white) }
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 20) {
            Text(text).font(.title2.bold()).multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Button("Try again") { session.open() }.buttonStyle(.glassProminent).foregroundStyle(Color.onAccent)
                Button("Close") { dismiss() }.buttonStyle(.glass(.clear))
            }
            .controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(40)
    }

    private var controls: some View {
        VStack {
            HStack(spacing: 12) {
                button("Close", "xmark") { dismiss() }.glassEffect(.clear.interactive(), in: .circle)
                Text(session.channel.name).font(.headline).lineLimit(1).shadow(radius: 6).frame(maxWidth: .infinity)
                HStack(spacing: 0) {
                    Menu {
                        ForEach(session.qualities, id: \.name) { quality in
                            Button { session.choose(quality) } label: {
                                if quality == session.quality { Label(quality.name, systemImage: "checkmark") } else { Text(quality.name) }
                            }
                        }
                    } label: {
                        Label("Quality", systemImage: "gearshape").labelStyle(.iconOnly).frame(width: 48, height: 48).contentShape(.rect)
                    }
                    if PictureInPicture.isSupported { button("Picture in picture", "pip.enter") { session.openSmallWindow() } }
                    button("Play on TV", "tv") { showsPlayOn = true }
                        .popover(isPresented: $showsPlayOn) {
                            PlayOnMenu(play: { tv.handOff(session) }, addTV: nil, done: { showsPlayOn = false })
                                .presentationCompactAdaptation(.popover)
                        }
                }
                .glassEffect(.clear.interactive(), in: .capsule)
                .disabled(session.phase != .playing)
            }
            Spacer()
            if session.phase == .playing {
                HStack(spacing: 34) {
                    button(player.state.paused ? "Play" : "Pause", player.state.paused ? "play.fill" : "pause.fill") {
                        session.togglePause()
                        hideSoon()
                    }
                    Button("Back to live", systemImage: "dot.radiowaves.left.and.right") { session.open() }.frame(height: 48)
                }
                .padding(.horizontal, 24)
                .glassEffect(.clear, in: .capsule)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(.white)
        .padding(20)
    }

    private func button(_ title: String, _ symbol: String, _ press: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: press).labelStyle(.iconOnly).frame(width: 48, height: 48).contentShape(.rect)
    }

    private func hideSoon() {
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showsControls = false }
        }
    }
}

/// Plays a typed channel, before a page for Twitch is made. Settings, Twitch test.
struct TwitchTestPage: View {
    @Environment(Navigation.self) private var navigation
    @AppStorage("twitchChannel") private var text = ""
    @State private var opened: String?
    @State private var isOpening = false
    private let tv = TVModel.shared

    var body: some View {
        CardForm {
            Section {
                TextField("Channel name or link", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                PasteButton(payloadType: String.self) { if let first = $0.first { text = first } }
                Button("Play") { if let channel { navigation.watching = .live(LiveSession(channel)) } }.disabled(channel == nil)
            } header: {
                Text("1. Play in AirTV")
            } footer: {
                Text("Choose a channel that is live now. To hand it to your TV, tap the TV icon over the video. AirTV asks Twitch for the stream without signing in, and adverts stay in it.")
            }
            Section {
                if tv.paired != nil {
                    Button("Open the Twitch app on \(tv.name)") { open() }.disabled(channel == nil || isOpening)
                    if let opened { Text(opened) }
                } else {
                    Text("Add a TV in Settings, under TV.")
                }
            } header: {
                Text("2. Twitch's own app")
            } footer: {
                Text("Install Twitch on the TV and switch the TV on first. This shows whether the app opens at the channel. To try your other TV, choose it with the TV button in the Library.")
            }
        }
    }

    private var channel: TwitchChannel? { TwitchChannel(text) }

    private func open() {
        guard let channel else { return }
        (isOpening, opened) = (true, nil)
        Task {
            opened = await tv.openTwitchApp(channel) ?? "The TV accepted it. Check what it shows."
            isOpening = false
        }
    }
}
