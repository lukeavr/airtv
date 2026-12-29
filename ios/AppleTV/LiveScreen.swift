import SwiftUI

/// A live channel, chosen here or handed over by an iPad or iPhone.
struct LiveScreen: View {
    private enum Spot: Hashable { case screen, live, pause }

    var session: LiveSession
    @State private var showsPanel = true
    @State private var hiding: Task<Void, Never>?
    @FocusState private var focus: Spot?
    private let player = PlayerModel.shared
    private let playback = TVPlayback.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerSurface().opacity(session.phase == .playing ? 1 : 0).ignoresSafeArea()
            switch session.phase {
            case .failed(let text): message(text)
            case .ended: message("The stream has ended.")
            case .opening: loading
            case .playing: playing
            }
        }
        .onPlayPauseCommand { toggle() }
        .onDisappear { hiding?.cancel() }
    }

    private var loading: some View {
        VStack(spacing: 40) {
            LoadingSymbol()
            Text(session.channel.name).font(.system(size: 42, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .onExitCommand { playback.stop() }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 60) {
            Text(text).font(.system(size: 72, weight: .bold)).multilineTextAlignment(.center).frame(maxWidth: 1500)
            HStack(spacing: 36) {
                Button("Try again") { session.open() }
                Button("Back") { playback.stop() }
            }
        }
        .buttonStyle(PillButton())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand { playback.stop() }
    }

    private var playing: some View {
        ZStack(alignment: .bottom) {
            Button { toggle() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(CardButton())
                .focused($focus, equals: .screen)
                .onMoveCommand { _ in show() }
                .disabled(showsPanel)
                .ignoresSafeArea()
                .accessibilityLabel("Video")
            if session.isWaiting { ProgressView().controlSize(.extraLarge).frame(maxHeight: .infinity) }
            if showsPanel { panel }
        }
        .animation(.easeOut(duration: 0.2), value: showsPanel)
        .onExitCommand { if showsPanel { hide() } else { playback.stop() } }
        .onChange(of: focus) { hideSoon() }
        .onAppear { show() }
    }

    private var panel: some View {
        HStack(spacing: 30) {
            VStack(alignment: .leading, spacing: 6) {
                Text(session.channel.name).font(.system(size: 48, weight: .bold)).lineLimit(1)
                if let origin = playback.origin { Text("Continued from \(origin)").font(.system(size: 32)).foregroundStyle(Color.quiet) }
            }
            Spacer(minLength: 40)
            Button("Back to live") { session.open() }.focused($focus, equals: .live)
            Button(player.state.paused ? "Play" : "Pause") { toggle() }.focused($focus, equals: .pause)
        }
        .buttonStyle(PillButton())
        .padding(.horizontal, 51)
        .padding(.vertical, 42)
        .background(Color.panel.opacity(0.6), in: .rect(cornerRadius: 51))
        .glassEffect(.regular, in: .rect(cornerRadius: 51))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func toggle() {
        session.togglePause()
        show()
    }

    private func show() {
        showsPanel = true
        move(focusTo: .pause)
        hideSoon()
    }

    private func hide() {
        hiding?.cancel()
        showsPanel = false
        move(focusTo: .screen)
    }

    /// What gets the focus has to be on the screen first.
    private func move(focusTo spot: Spot) {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            focus = spot
        }
    }

    private func hideSoon() {
        hiding?.cancel()
        guard showsPanel else { return }
        hiding = Task {
            repeat { try? await Task.sleep(for: .seconds(5)) } while !Task.isCancelled && player.state.paused
            if !Task.isCancelled { hide() }
        }
    }
}
