import SwiftUI

/// The video, with what it needs over it: loading, the panel, the skip button, the end and problems.
struct PlayerScreen: View {
    private let playback = TVPlayback.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let live = playback.live { LiveScreen(session: live).id(ObjectIdentifier(live)) }
            if let session = playback.session { PlayerStage(session: session).id(ObjectIdentifier(session)) }
        }
    }
}

private enum PlayerList: Hashable { case audio, subtitles, skips }

private struct PlayerStage: View {
    private enum Spot: Hashable {
        case screen, offer, scrub, pause
        case list(PlayerList)
    }

    var session: PlayerSession
    @State private var showsPanel = false
    @State private var list: PlayerList?
    @State private var hiding: Task<Void, Never>?
    /// Where the presses of left and right lead, until the video goes there.
    @State private var target: Double?
    @State private var skipping: Task<Void, Never>?
    @State private var pressed = (time: Date.distantPast, count: 0)
    /// The skip button that was put away with Back.
    @State private var refused: SkipPart?
    @FocusState private var focus: Spot?
    private let player = PlayerModel.shared
    private let playback = TVPlayback.shared

    private static let skip = 10.0
    private static let longSkip = 30.0
    private static let panelTime = 5.0

    var body: some View {
        ZStack {
            PlayerSurface().opacity(isShowingVideo ? 1 : 0).ignoresSafeArea()
            if let next = session.nextStreams {
                StreamsScreen(choice: .init(title: next.title, name: next.name, season: next.place.season, episode: next.place.episode, provider: next.provider)) {
                    session.playNextEpisodeVideo($0)
                }
                .pageLook()
                .onExitCommand { session.dismissNextStreams() }
            } else {
                switch session.phase {
                case .failed(let text): failed(text)
                case .ended: ended
                case .opening: loading
                case .playing: if playback.isStarting { loading } else { playing }
                }
            }
        }
        .overlay(alignment: .top) { note }
        .onPlayPauseCommand { togglePause() }
        .onChange(of: session.video.id) { (refused, target, list) = (nil, nil, nil) }
        .onDisappear {
            hiding?.cancel()
            skipping?.cancel()
        }
    }

    private var isShowingVideo: Bool { session.phase == .playing && !playback.isStarting }

    @ViewBuilder
    private var note: some View {
        if let text = session.subtitleNote ?? session.nextProblem {
            Text(text).font(.system(size: 36, weight: .semibold)).multilineTextAlignment(.center).shadow(color: .black, radius: 8).padding(.top, 24)
                .task(id: text) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { session.clearNextProblem() }
                }
        }
    }

    // MARK: Before, after and instead of the video

    private var loading: some View {
        VStack(spacing: 40) {
            LoadingSymbol()
            Text(TitleStore.shared.name(of: session.video)).font(.system(size: 42, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: 1500)
            Text(session.isSlow ? "This is taking longer than usual." : " ").font(.system(size: 32)).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Gives the remote's Back button something to work with.
        .focusable()
        .onExitCommand { playback.stop() }
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 60) {
            Text(text).font(.system(size: 72, weight: .bold)).multilineTextAlignment(.center).frame(maxWidth: 1500)
            HStack(spacing: 36) {
                Button("Try again") { playback.tryAgain() }
                Button("Back") { playback.stop() }
            }
        }
        .buttonStyle(PillButton())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand { playback.stop() }
    }

    @ViewBuilder
    private var ended: some View {
        if session.canPlayNext {
            VStack(spacing: 60) {
                VStack(spacing: 15) {
                    Text(session.endedNextIsEpisode ? "Next episode" : "Next in this folder").font(.system(size: 38)).foregroundStyle(Color.quiet)
                    Text(session.endedNext.map { TitleStore.shared.name(of: $0) } ?? session.nextEpisodeName).font(.system(size: 72, weight: .bold))
                        .multilineTextAlignment(.center).frame(maxWidth: 1500)
                }
                HStack(spacing: 36) {
                    Button("Play next") { playback.next() }
                    Button("Back") { playback.stop() }
                }
            }
            .buttonStyle(PillButton())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onExitCommand { playback.stop() }
        } else {
            ZStack { if session.isCheckingNextEpisode { ProgressView().controlSize(.extraLarge) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity).focusable().onExitCommand { playback.stop() }
        }
    }

    // MARK: The video

    /// A part to skip shows its button by itself. Next episode alone comes with the panel.
    private var offer: (name: String, press: () -> Void)? {
        guard list == nil else { return nil }
        if let part = session.skippable, let name = session.skipLabel(part), showsPanel || refused != part { return (name, { session.skip(part) }) }
        return showsPanel && session.hasNextEpisode ? ("Next episode", { session.playNextEpisode() }) : nil
    }

    private var playing: some View {
        let offer = offer
        return ZStack {
            // Takes the presses while nothing else is on the screen.
            Button { togglePause() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(CardButton())
                .focused($focus, equals: .screen)
                .onMoveCommand { move($0) }
                .disabled(showsPanel || offer != nil)
                .ignoresSafeArea()
                .accessibilityLabel("Video")
            if session.isWaiting { ProgressView().controlSize(.extraLarge) }
            VStack(alignment: .trailing, spacing: 24) {
                Spacer()
                if let offer {
                    Button(offer.name, systemImage: "forward.end.fill", action: offer.press)
                        .buttonStyle(PillButton(height: 96))
                        .focused($focus, equals: .offer)
                        .onMoveCommand { if !showsPanel { move($0) } }
                }
                if let list { menu(list) }
                if showsPanel { panel }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .animation(.easeOut(duration: 0.2), value: showsPanel)
        .animation(.easeOut(duration: 0.2), value: offer?.name)
        .onExitCommand { back() }
        .onChange(of: focus) { hideSoon() }
        .onAppear { if player.state.paused { show(.pause) } }
    }

    private var panel: some View {
        let state = player.state
        let position = target ?? state.position
        return VStack(spacing: 30) {
            HStack(spacing: 21) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(TitleStore.shared.name(of: session.video)).font(.system(size: 48, weight: .bold)).lineLimit(1)
                    if let origin = playback.origin { Text("Continued from \(origin)").font(.system(size: 32)).foregroundStyle(Color.quiet) }
                }
                Spacer(minLength: 40)
                round(.audio, "Audio", "waveform")
                round(.subtitles, "Subtitles", "captions.bubble")
                round(.skips, "Skip times", "forward.end")
                Button(state.paused ? "Play" : "Pause", systemImage: state.paused ? "play.fill" : "pause.fill") { togglePause() }
                    .buttonStyle(RoundButton())
                    .focused($focus, equals: .pause)
            }
            .focusSection()
            HStack(spacing: 30) {
                Text(clock(position))
                Button { togglePause() } label: { ScrubLine(share: state.duration > 0 ? position / state.duration : 0) }
                    .buttonStyle(CardButton())
                    .focused($focus, equals: .scrub)
                    .onMoveCommand { direction in
                        switch direction {
                        case .up: focus = .pause
                        case .down: hide()
                        default: move(direction)
                        }
                    }
                    .accessibilityLabel("Position")
                    .accessibilityValue(clock(position))
                Text(state.duration > 0 ? "-" + clock(state.duration - position) : "")
            }
            .font(.system(size: 32).monospacedDigit())
        }
        .padding(.horizontal, 51)
        .padding(.vertical, 42)
        .background(Color.panel.opacity(0.6), in: .rect(cornerRadius: 51))
        .glassEffect(.regular, in: .rect(cornerRadius: 51))
        .disabled(list != nil)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func round(_ kind: PlayerList, _ name: String, _ symbol: String) -> some View {
        Button(name, systemImage: symbol) { list = kind }.buttonStyle(RoundButton()).focused($focus, equals: .list(kind))
    }

    // MARK: Lists

    private func menu(_ kind: PlayerList) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                switch kind {
                case .skips:
                    if session.isCheckingSkips {
                        line("Looking for skip times…") {}
                    } else if session.skipParts.isEmpty {
                        line("No skip times found.") {}
                    } else {
                        ForEach(session.skipParts, id: \.self) { part in line("\(part.kind.title) \(clock(part.start))–\(clock(part.end))") {} }
                    }
                case .audio:
                    ForEach(session.audioTracks) { track in line(track.menuName, isOn: track.selected) { session.chooseAudio(track) } }
                    if session.audioTracks.isEmpty { line("Track 1", isOn: true) {} }
                case .subtitles: subtitles
                }
            }
            .padding(18)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 860)
        .frame(maxHeight: 560)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.panel.opacity(0.95), in: .rect(cornerRadius: 39))
        .overlay { RoundedRectangle(cornerRadius: 39).strokeBorder(.white.opacity(0.14)) }
        .focusSection()
        .transition(.opacity)
    }

    @ViewBuilder
    private var subtitles: some View {
        let now = session.webSubtitle
        if now != nil {
            // The list stays open, so that the words can be moved a few steps while they are read.
            line("Show subtitles earlier", closes: false) { session.moveSubtitles(by: -WebSubtitle.step) }
            line("Show subtitles later", closes: false) { session.moveSubtitles(by: WebSubtitle.step) }
        }
        let isOff = session.subtitleFile == nil && now == nil && !session.isFindingSubtitles && !session.subtitleTracks.contains(where: \.selected)
        line("Off", isOn: isOff) { session.chooseSubtitles(PlayerTrack?.none) }
        ForEach(session.subtitleTracks) { track in line(track.menuName, isOn: track.selected) { session.chooseSubtitles(track) } }
        ForEach(session.subtitleFiles, id: \.id) { file in line(file.name, isOn: session.subtitleFile == file) { session.chooseSubtitles(file) } }
        ForEach(session.foundSubtitles, id: \.subtitle.file) { found in
            let isOn = now?.subtitle.file == found.subtitle.file
            line(found.name, isOn: isOn) { if !isOn { session.chooseSubtitles(found) } }
        }
        if let now, !session.foundSubtitles.contains(where: { $0.subtitle.file == now.subtitle.file }) { line("English, found online", isOn: true) {} }
        if session.isFindingSubtitles {
            line("Finding English subtitles…", isOn: true) {}
        } else if session.foundSubtitles.isEmpty {
            line(now == nil ? "Find English subtitles" : "Find other English subtitles") { session.findSubtitles() }
        }
    }

    private func line(_ name: String, isOn: Bool = false, closes: Bool = true, choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            if closes { closeList() } else { hideSoon() }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "checkmark").opacity(isOn ? 1 : 0)
                Text(name).lineLimit(1)
            }
            .font(.system(size: 34))
        }
        .buttonStyle(MenuLine())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func closeList() {
        let kind = list
        list = nil
        if let kind { move(focusTo: .list(kind)) }
        hideSoon()
    }

    // MARK: The remote

    private func togglePause() {
        guard isShowingVideo else { return }
        session.togglePause()
        if !showsPanel { show(.pause) }
        hideSoon()
    }

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .left, .right:
            // Holding the button repeats it, and goes further each time.
            pressed = Date.now.timeIntervalSince(pressed.time) < 0.35 ? (.now, pressed.count + 1) : (.now, 0)
            let step = pressed.count > 3 ? Self.longSkip : Self.skip
            let duration = player.state.duration
            target = max(0, min((target ?? player.livePosition) + (direction == .left ? -step : step), duration > 0 ? duration : .infinity))
            if !showsPanel { show(.scrub) }
            hideSoon()
            skipping?.cancel()
            skipping = Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let wanted = target else { return }
                let seeks = player.state.seeks
                session.seek(to: wanted)
                // The line stays at the new place until the video is there.
                for _ in 0..<40 where player.state.seeks == seeks && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                if !Task.isCancelled { target = nil }
            }
        case .up, .down: show(.pause)
        default: break
        }
    }

    private func back() {
        if list != nil {
            closeList()
        } else if showsPanel {
            hide()
        } else if let part = session.skippable, refused != part {
            refused = part
        } else {
            playback.stop()
        }
    }

    private func show(_ spot: Spot) {
        showsPanel = true
        move(focusTo: spot)
        hideSoon()
    }

    /// What gets the focus has to be on the screen first.
    private func move(focusTo spot: Spot) {
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            focus = spot
        }
    }

    private func hide() {
        hiding?.cancel()
        (showsPanel, list) = (false, nil)
        move(focusTo: offer == nil ? .screen : .offer)
    }

    private func hideSoon() {
        hiding?.cancel()
        guard showsPanel else { return }
        hiding = Task {
            repeat { try? await Task.sleep(for: .seconds(Self.panelTime)) } while !Task.isCancelled && player.state.paused
            if !Task.isCancelled { hide() }
        }
    }
}

/// How far the video is, with a knob while it can be moved.
private struct ScrubLine: View {
    @Environment(\.isFocused) private var isFocused
    var share: Double

    var body: some View {
        GeometryReader { space in
            let place = space.size.width * min(1, max(0, share))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: 12)
                Capsule().fill(Color.accentLine).frame(width: place, height: 12)
                Circle().fill(.white).frame(width: 27, height: 27)
                    .overlay { if isFocused { Circle().inset(by: -Measure.ring / 2).stroke(Color.accentLine, lineWidth: Measure.ring) } }
                    .offset(x: place - 13.5)
            }
            .frame(height: 44)
        }
        .frame(height: 44)
    }
}

private struct RoundButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(isFocused ? Color.onChosen : .words)
                .frame(width: 102, height: 102)
                .background(isFocused ? Color.chosen : .white.opacity(0.14), in: .circle)
                .overlay { if isFocused { Circle().inset(by: -Measure.ring / 2).stroke(Color.accentLine, lineWidth: Measure.ring) } }
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
        }
    }
}

private struct MenuLine: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        @Environment(\.isFocused) private var isFocused
        var configuration: Configuration

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                .padding(.horizontal, 36)
                .foregroundStyle(isFocused ? Color.onChosen : .words)
                .background(isFocused ? Color.chosen : .clear, in: .rect(cornerRadius: 27))
                .contentShape(.rect)
        }
    }
}
