import SwiftUI

struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State var session: PlayerSession
    @State private var showsControls = true
    @State private var menu: PlayerMenu?
    @State private var hideTask: Task<Void, Never>?
    /// Where the scrub bar is being dragged to.
    @State private var dragged: Double?
    @State private var skipping = TapSkip()
    @State private var ripples: [Ripples.Ripple] = []
    @State private var level: (kind: PlayerGestures.Swipe, value: Double)?

    @State private var addsTV = false

    private static let skipLength = 10.0
    private static let hidesAfter: Duration = {
        #if DEBUG
        // The tests look at one button at a time, which can take longer than the controls stay.
        if let text = ProcessInfo.processInfo.environment["AIRTV_CONTROLS"], let seconds = Double(text) { return .seconds(seconds) }
        #endif
        return .seconds(3)
    }()
    private let player = PlayerModel.shared

    var body: some View {
        ZStack {
            Color.black
            PlayerSurface().opacity(session.phase == .playing ? 1 : 0)
            PlayerGestures(tapped: tapped, twoFingerTapped: twoFingerTapped) { kind, value in
                level = value.map { (kind, $0) }
            }
            .accessibilityHidden(true)
            Ripples(ripples: ripples)
            if let shown = skipping.shown { SkipLabel(seconds: shown) }
            status
        }
        .ignoresSafeArea()
        .overlay { if isShowingControls { controls.transition(.opacity) } }
        .overlay(alignment: .top) {
            VStack(spacing: 12) {
                HandoffLine(session: session)
                if let level { LevelIndicator(kind: level.kind, level: level.value) }
                if let note = session.subtitleNote {
                    Text(note)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(radius: 6)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.top, 84)
        }
        .overlay(alignment: .bottomTrailing) { skipButton }
        .animation(.easeOut(duration: 0.2), value: isShowingControls)
        .animation(.easeOut(duration: 0.2), value: isShowingSkip)
        .persistentSystemOverlays(.hidden)
        // Showing and hiding it with the controls made it flash and moved the top bar.
        .statusBarHidden()
        .environment(\.colorScheme, .dark)
        .tint(.amber)
        .onAppear {
            session.begin()
            hideSoon()
        }
        .onDisappear {
            // Closing the player also gives up on the TV.
            if !session.isOnTV { TVModel.shared.cancelHandoff() }
            session.close()
        }
        .sheet(isPresented: $addsTV) { AddTVView { TVModel.shared.handOff(session) } }
        .onChange(of: scene) { _, phase in
            if phase == .background { session.leftApp() }
            if phase == .active { session.returned() }
        }
        .onChange(of: player.state.paused) { hideSoon() }
        .onChange(of: menu) { hideSoon() }
        .task(id: endKey) {
            // Without another video, the player closes 5 seconds after the end. Starts over when
            // The Movie Database answers or the next episode appears.
            guard session.phase == .ended, !session.isCheckingNextEpisode, !session.canPlayNext else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, session.phase == .ended, !session.canPlayNext { dismiss() }
        }
        .stremioSheet(
            isPresented: Binding(get: { session.nextStreams != nil }, set: { if !$0 { session.dismissNextStreams() } }),
            id: session.nextStreams?.title, name: session.nextStreams?.name ?? "",
            season: session.nextStreams?.place.season, episode: session.nextStreams?.place.episode,
            preferProvider: session.nextStreams?.provider
        ) { video in session.playNextEpisodeVideo(video) }
        .alert("Next episode", isPresented: Binding(get: { session.nextProblem != nil }, set: { if !$0 { session.clearNextProblem() } })) {
            Button("OK", role: .cancel) { session.clearNextProblem() }
        } message: {
            Text(session.nextProblem ?? "")
        }
    }

    private var isShowingControls: Bool {
        if session.phase != .playing { return true }
        return showsControls || player.state.paused || menu != nil || voiceOver
    }

    /// Only the skip button shows over the video while the other controls are hidden.
    private var isShowingSkip: Bool { session.skippable != nil || isShowingNextOnly }
    /// Next episode without a skip part follows the rest of the player controls, unlike the skip buttons.
    private var isShowingNextOnly: Bool { isShowingControls && session.phase == .playing && session.hasNextEpisode }
    /// Restarts the end timer when what comes next is known or changes.
    private var endKey: String {
        "\(session.phase == .ended) \(session.isCheckingNextEpisode) \(session.canPlayNext)"
    }

    @ViewBuilder
    private var skipButton: some View {
        if isShowingSkip {
            if let part = session.skippable, let label = session.skipLabel(part) {
                Button(label, systemImage: "forward.end.fill") { session.skip(part) }
                    .font(.headline)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .foregroundStyle(.white)
                    .padding(.trailing, 28)
                    // Stays above the scrub bar.
                    .padding(.bottom, isShowingControls ? 96 : 40)
                    .transition(.opacity)
                    .accessibilityIdentifier("skip")
            } else if isShowingNextOnly {
                Button("Next episode", systemImage: "forward.end.fill") { session.playNextEpisode() }
                    .font(.headline)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .foregroundStyle(.white)
                    .padding(.trailing, 28)
                    // Stays above the scrub bar.
                    .padding(.bottom, isShowingControls ? 96 : 40)
                    .transition(.opacity)
                    .accessibilityIdentifier("skip")
            }
        }
    }

    // MARK: Messages in the middle

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .failed(let text):
            PlayerMessage(text: text) {
                Button("Try again") { session.tryAgain() }.buttonStyle(.glassProminent).foregroundStyle(Color.onAmber)
                Button("Close") { dismiss() }.buttonStyle(.glass)
            }
        case .ended:
            if let next = session.endedNext {
                PlayerMessage(caption: session.endedNextIsEpisode ? "Next episode" : "Next in this folder", text: TitleStore.shared.name(of: next)) {
                    Button("Play next") { session.playNext(next) }.buttonStyle(.glassProminent).foregroundStyle(Color.onAmber)
                        .contextMenu { VersionButtons(video: next) { session.playNext($0) } }
                    Button("Close") { dismiss() }.buttonStyle(.glass)
                }
            } else if session.hasNextEpisode {
                PlayerMessage(caption: "Next episode", text: session.nextEpisodeName) {
                    Button("Play next") { session.playNextEpisode() }.buttonStyle(.glassProminent).foregroundStyle(Color.onAmber)
                    Button("Close") { dismiss() }.buttonStyle(.glass)
                }
            } else if session.isCheckingNextEpisode {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large).tint(.white)
                    Button("Close") { dismiss() }.buttonStyle(.glass)
                }
                .controlSize(.large)
                .foregroundStyle(.white)
            }
        case .opening, .playing:
            if session.isWaiting {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.large).tint(.white)
                    if session.isSlow {
                        Text("Slow connection")
                        Button("Try again") { session.tryAgain() }.buttonStyle(.glass)
                    }
                }
                .foregroundStyle(.white)
                // Leaves room for the buttons in the middle.
                .offset(y: isShowingControls && session.phase == .playing ? 110 : 0)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        GlassEffectContainer {
            ZStack {
                VStack {
                    top
                    Spacer()
                    if session.phase == .playing { bottom }
                }
                if session.phase == .playing { middle }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        // Clear glass lets the picture through, so the edges are darkened a little to keep white symbols easy to see on a bright scene.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom).frame(height: 150)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private var top: some View {
        HStack(spacing: sizeClass == .compact ? 8 : 16) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .frame(width: sizeClass == .compact ? 40 : 48, height: 48)
                .contentShape(.circle)
                .glassEffect(.clear.interactive(), in: .circle)
                .accessibilityIdentifier("close")
            Text(TitleStore.shared.name(of: session.video))
                .font(.headline)
                .lineLimit(1)
                .shadow(radius: 6)
                .frame(maxWidth: .infinity)
            HStack(spacing: 0) {
                menuButton(.skipTimes, "Skip times", "forward.end")
                menuButton(.audio, "Audio", "waveform")
                menuButton(.subtitles, "Subtitles", "captions.bubble")
                if PictureInPicture.isSupported {
                    Button("Picture in picture", systemImage: "pip.enter") { session.openSmallWindow() }
                        .labelStyle(.iconOnly)
                        .frame(width: buttonWidth, height: 48)
                        .contentShape(.rect)
                }
                Button("Play on TV", systemImage: "tv") { menu = .playOn }
                    .labelStyle(.iconOnly)
                    .frame(width: buttonWidth, height: 48)
                    .contentShape(.rect)
                    .popover(isPresented: Binding(get: { menu == .playOn }, set: { if !$0, menu == .playOn { menu = nil } })) {
                        PlayOnMenu(session: session, addTV: { addsTV = true }, done: { menu = nil })
                            .presentationCompactAdaptation(.popover)
                    }
            }
            .glassEffect(.clear.interactive(), in: .capsule)
            .disabled(session.phase != .playing)
        }
        .buttonStyle(.plain)
        .font(.system(size: 18, weight: .semibold))
    }

    private func menuButton(_ kind: PlayerMenu, _ title: String, _ symbol: String) -> some View {
        Button(title, systemImage: symbol) { menu = kind }
            .labelStyle(.iconOnly)
            .frame(width: buttonWidth, height: 48)
            .contentShape(.rect)
            .popover(isPresented: Binding(get: { menu == kind }, set: { if !$0, menu == kind { menu = nil } })) {
                TrackMenu(session: session, kind: kind) { menu = nil }
                    .presentationCompactAdaptation(.popover)
            }
    }

    private var middle: some View {
        HStack(spacing: 34) {
            Button("Back 10 seconds", systemImage: "10.arrow.trianglehead.counterclockwise") { skip(-Self.skipLength) }
                .frame(width: 56, height: 92)
                .contentShape(.rect)
            Button(player.state.paused ? "Play" : "Pause", systemImage: player.state.paused ? "play.fill" : "pause.fill") {
                session.togglePause()
            }
            .font(.system(size: 38))
            .frame(width: 64, height: 92)
            .contentShape(.rect)
            .contentTransition(.symbolEffect(.replace))
            .accessibilityIdentifier("pause")
            Button("Forward 10 seconds", systemImage: "10.arrow.trianglehead.clockwise") { skip(Self.skipLength) }
                .frame(width: 56, height: 92)
                .contentShape(.rect)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 28, weight: .semibold))
        .frame(height: 92)
        .shadow(color: .black.opacity(0.6), radius: 10)
    }

    private var bottom: some View {
        let position = dragged ?? player.state.position
        return HStack(spacing: 14) {
            Text(clock(position)).accessibilityIdentifier("position")
            ScrubBar(position: position, duration: session.duration) { target, finished in
                dragged = finished ? nil : target
                if finished { session.seek(to: target) }
                hideSoon()
            }
            Text("-" + clock(session.duration - position))
        }
        .font(.subheadline.monospacedDigit())
        .padding(.horizontal, 20)
        .frame(height: 56)
        .glassEffect(.clear, in: .capsule)
    }

    // MARK: Behaviour

    private func hideSoon() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: Self.hidesAfter)
            if !Task.isCancelled, dragged == nil { showsControls = false }
        }
    }

    private func skip(_ seconds: Double) {
        session.seek(to: session.position + seconds)
        hideSoon()
    }

    /// One tap shows or hides the controls. More taps on the left or right third skip, 10 seconds each.
    private func tapped(at place: CGPoint, width: CGFloat) {
        guard session.phase == .playing else { return }
        let share = place.x / max(1, width)
        let side: TapSkip.Side = share < 1 / 3 ? .left : share > 2 / 3 ? .right : .middle
        let first = skipping.place
        switch skipping.tap(side, at: place) {
        case .waitForSecond:
            let tap = skipping.count
            Task {
                try? await Task.sleep(for: .milliseconds(side == .middle ? 0 : 280))
                guard skipping.count == tap else { return }
                showsControls = !isShowingControls
                hideSoon()
            }
        case .skip(let total):
            // The first tap gets its ripple only now, because until now it could have been a single tap.
            if abs(total) == Self.skipLength, let first { ripple(at: first) }
            ripple(at: place)
            let tap = skipping.count
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard skipping.count == tap else { return }
                session.seek(to: session.position + total)
                skipping.finish()
            }
        }
    }

    private func ripple(at place: CGPoint) {
        let ripple = Ripples.Ripple(place: place)
        ripples.append(ripple)
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            ripples.removeAll { $0 == ripple }
        }
    }

    private func twoFingerTapped() {
        guard session.phase == .playing else { return }
        session.togglePause()
        hideSoon()
    }

    /// A little narrower on a phone in portrait, so that the title keeps its room with five buttons.
    private var buttonWidth: CGFloat { sizeClass == .compact ? 40 : 52 }
}

private enum PlayerMenu: Equatable { case skipTimes, audio, subtitles, playOn }

/// Counts quick taps on one side of the video.
private struct TapSkip {
    enum Side { case left, middle, right }
    enum Result { case waitForSecond, skip(Double) }

    /// The total being skipped, while tapping.
    private(set) var shown: Double?
    private(set) var count = 0
    /// Where the last tap was.
    private(set) var place: CGPoint?
    private var last: (side: Side, time: Date)?

    mutating func tap(_ side: Side, at place: CGPoint) -> Result {
        count += 1
        self.place = place
        let isQuick = last.map { $0.side == side && Date.now.timeIntervalSince($0.time) < (shown == nil ? 0.28 : 0.5) } ?? false
        last = (side, .now)
        guard side != .middle, isQuick else {
            shown = nil
            return .waitForSecond
        }
        let total = (shown ?? 0) + (side == .left ? -10 : 10)
        shown = total
        return .skip(total)
    }

    mutating func finish() {
        shown = nil
        last = nil
    }
}

private struct SkipLabel: View {
    var seconds: Double

    var body: some View {
        Text(seconds < 0 ? "Back \(Int(-seconds)) s" : "Forward \(Int(seconds)) s")
            .font(.title2.bold())
            .foregroundStyle(.white)
            .shadow(radius: 8)
            .frame(maxWidth: .infinity, alignment: seconds < 0 ? .leading : .trailing)
            .padding(.horizontal, 80)
            .allowsHitTesting(false)
    }
}

private struct PlayerMessage<Buttons: View>: View {
    var caption: String?
    var text: String
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 12) {
            if let caption { Text(caption).foregroundStyle(.secondary) }
            Text(text).font(.title2.bold())
            HStack(spacing: 12) { buttons }.controlSize(.large).padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: 600)
    }
}

/// The line that shows and changes the position. It moves the video only when the finger lifts.
struct ScrubBar: View {
    var position: Double
    var duration: Double
    var moved: (_ target: Double, _ finished: Bool) -> Void

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let share = duration > 0 ? min(1, max(0, position / duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: 5)
                Capsule().fill(Color.amber).frame(width: width * share, height: 5)
                Circle().fill(.white).frame(width: 16, height: 16).offset(x: width * share - 8)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { moved(time(at: $0.location.x, of: width), false) }
                    .onEnded { moved(time(at: $0.location.x, of: width), true) }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(clock(position)) of \(clock(duration))")
        .accessibilityAdjustableAction { direction in
            moved(position + (direction == .increment ? 10 : -10), true)
        }
    }

    private func time(at x: Double, of width: Double) -> Double { min(1, max(0, x / max(1, width))) * duration }
}

/// Lists the audio tracks, the subtitles, or the skip times that were found.
private struct TrackMenu: View {
    var session: PlayerSession
    var kind: PlayerMenu
    var done: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch kind {
                case .skipTimes:
                    if session.isCheckingSkips {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Checking skip times…")
                        }
                        .padding(.horizontal, 20)
                        .frame(minHeight: 46)
                    } else if session.skipParts.isEmpty {
                        Text("No skip times found.")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 46)
                    } else {
                        ForEach(session.skipParts, id: \.self) { part in
                            HStack {
                                Text(part.kind.title)
                                Spacer(minLength: 16)
                                Text("\(clock(part.start))–\(clock(part.end))").monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 20)
                            .frame(minHeight: 46)
                            .accessibilityElement(children: .combine)
                        }
                    }
                case .audio:
                    ForEach(session.audioTracks) { track in
                        row(track.menuName, chosen: track.selected) { session.chooseAudio(track) }
                    }
                case .subtitles:
                    let isOff = session.subtitleFile == nil && session.webSubtitle == nil && !session.isFindingSubtitles && !session.subtitleTracks.contains(where: \.selected)
                    row("Off", chosen: isOff) { session.chooseSubtitles(nil as PlayerTrack?) }
                    ForEach(session.subtitleTracks) { track in
                        row(track.menuName, chosen: track.selected) { session.chooseSubtitles(track) }
                    }
                    ForEach(session.subtitleFiles, id: \.id) { file in
                        row(file.name, chosen: session.subtitleFile == file) { session.chooseSubtitles(file) }
                    }
                    webSubtitles
                case .playOn: EmptyView()
                }
            }
            .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 280, maxWidth: 420, maxHeight: 420)
    }

    /// The English subtitles found online, or a way to find them, with buttons to move the one that is on.
    @ViewBuilder
    private var webSubtitles: some View {
        let now = session.webSubtitle
        ForEach(session.foundSubtitles, id: \.subtitle.file) { found in
            let isOn = now?.subtitle.file == found.subtitle.file
            row(found.name, chosen: isOn) { if !isOn { session.chooseSubtitles(found) } }
        }
        if let now, !session.foundSubtitles.contains(where: { $0.subtitle.file == now.subtitle.file }) {
            row("English, found online", chosen: true) {}
        }
        if session.isFindingSubtitles {
            HStack(spacing: 10) {
                ProgressView()
                Text("Finding English subtitles…")
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
        } else if session.foundSubtitles.isEmpty {
            row(now == nil ? "Find English subtitles" : "Find other English subtitles", chosen: false) { session.findSubtitles() }
        }
        if now != nil {
            // The menu stays open, so that the words can be moved a few steps while they are read.
            HStack {
                Text("Timing")
                Spacer(minLength: 16)
                Button("Earlier") { session.moveSubtitles(by: -WebSubtitle.step) }.accessibilityLabel("Show subtitles earlier")
                Button("Later") { session.moveSubtitles(by: WebSubtitle.step) }.accessibilityLabel("Show subtitles later")
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
        }
    }

    private func row(_ title: String, chosen: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            done()
        } label: {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 16)
                if chosen { Image(systemName: "checkmark").foregroundStyle(Color.amber) }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
