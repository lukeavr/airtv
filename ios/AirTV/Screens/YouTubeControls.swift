import SwiftUI

/// Beside Back on YouTube's page: starts the page's video on the TV in use, and stops it here. Holding it shows the other TVs, and this
/// person's other iPhones and iPads.
struct YouTubeTVButton: View {
    var web: SiteWeb
    @State private var addsTV = false
    private let youTube = YouTubeOnTV.shared
    private let tv = TVModel.shared

    var body: some View {
        let video = web.address.flatMap { YouTubeVideo($0.absoluteString) }
        Menu {
            ForEach(tv.allPaired) { one in
                Button {
                    if one.id != tv.paired?.id { tv.choose(one.id) }
                    play(video)
                } label: {
                    Label(one.name, systemImage: one.symbol)
                    if one.id == tv.paired?.id { Text("Connected TV") }
                }
            }
            ForEach(OtherDevices.shared.connected, id: \.sourceID) { device in
                Button { device.handOff(YouTubePage(view: web.view)) } label: {
                    Label(device.name, systemImage: device.symbol)
                    if !device.isReady { Text("Open AirTV there first") }
                }
                .disabled(!device.isReady)
            }
            Button(tv.paired == nil ? "Add a TV" : "Add another TV", systemImage: "plus") { addsTV = true }
        } label: {
            Label("Play on another device", systemImage: "tv")
        } primaryAction: {
            if tv.paired == nil { addsTV = true } else { play(video) }
        }
        .disabled(video == nil || youTube.isStarting || OtherDevices.shared.moving != nil)
        .accessibilityValue(tv.paired == nil ? "" : tv.name)
        .accessibilityHint("Hold for other TVs and devices")
        .sheet(isPresented: $addsTV) { AddTVView().sheetLook() }
    }

    private func play(_ video: YouTubeVideo?) {
        if let video { youTube.play(video, from: YouTubePage(view: web.view)) }
    }
}

/// Puts the page's video in iOS's small window, so that it plays on when AirTV is left.
struct YouTubeWindowButton: View {
    var web: SiteWeb

    var body: some View {
        Button("Picture in picture", systemImage: "pip.enter") {
            Task {
                guard await YouTubePage(view: web.view).toggleSmallWindow() == nil else { return }
                YouTubeOnTV.shared.notice = "This page has no video for picture in picture. Start the video first."
            }
        }
        .disabled(web.address.flatMap { YouTubeVideo($0.absoluteString) } == nil)
    }
}

/// Changes between YouTube's phone site and desktop site. The picture shows which one comes.
struct YouTubeDesktopButton: View {
    var web: SiteWeb

    var body: some View {
        let phone = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        Button(web.isDesktop ? "Mobile site" : "Desktop site", systemImage: web.isDesktop ? phone : "desktopcomputer") { web.switchDesktop() }
    }
}

/// What YouTube does on the TV, above the bottom bar in every place.
struct YouTubeBar: View {
    var playHere: () -> Void
    @State private var isPairing = false
    private let youTube = YouTubeOnTV.shared
    private let tv = TVModel.shared

    var body: some View {
        @Bindable var youTube = youTube
        VStack(spacing: 0) {
            if youTube.isStarting {
                bar {
                    ProgressView()
                    Text(tv.step == .waking ? "Waking \(tv.name)" : "Starting on \(tv.name)").lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel") { youTube.cancel() }.foregroundStyle(Color.accentLine)
                }
            } else if let device = OtherDevices.shared.moving {
                bar {
                    ProgressView()
                    Text("Starting on \(device.name)").lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel") { device.cancelMove() }.foregroundStyle(Color.accentLine)
                }
            } else if let device = OtherDevices.shared.connected.first(where: { $0.notice != nil }), let notice = device.notice {
                bar {
                    Text(notice).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("OK") { device.clearNotice() }.foregroundStyle(Color.accentLine)
                }
            } else if let notice = youTube.notice {
                bar {
                    Text(notice).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if youTube.offersPairing {
                        Button("Link") {
                            youTube.notice = nil
                            isPairing = true
                        }
                        .foregroundStyle(Color.accentLine)
                    }
                    Button("OK") { youTube.notice = nil }.foregroundStyle(Color.accentLine)
                }
            }
            // AirTV's own bar comes first, should both be on the TV for a moment.
            if youTube.isPlaying, !youTube.isStarting, !tv.isPlaying {
                bar {
                    Button { youTube.showsRemote = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "play.tv").foregroundStyle(Color.accentLine)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(youTube.name ?? "YouTube").lineLimit(1)
                                Text("On \(tv.name)").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityHint("Opens the remote")
                    Button(youTube.isPaused ? "Play" : "Pause", systemImage: youTube.isPaused ? "play.fill" : "pause.fill") { youTube.pauseOrPlay() }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
            }
        }
        .onChange(of: youTube.isPlaying) { _, plays in if !plays { youTube.showsRemote = false } }
        .sheet(isPresented: $youTube.showsRemote) {
            YouTubeRemoteView {
                youTube.showsRemote = false
                playHere()
            }
        }
        .sheet(isPresented: $isPairing) { YouTubePairing().sheetLook() }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 14, content: content)
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .frame(maxWidth: 560)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 30))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
    }
}

/// Controls YouTube's app on the TV, with the same buttons as AirTV's own remote.
private struct YouTubeRemoteView: View {
    var playHere: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dragged: Double?
    private let youTube = YouTubeOnTV.shared
    private let tv = TVModel.shared

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Button("Close", systemImage: "chevron.down") { dismiss() }
                    .labelStyle(.iconOnly)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                Spacer()
                Label(tv.name, systemImage: tv.symbol).font(.subheadline.weight(.medium))
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Text(youTube.name ?? "YouTube").font(.title2.bold()).multilineTextAlignment(.center)
                Text(status).foregroundStyle(.secondary)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { time in progress(at: time.date) }
            buttons
            if let volume = tv.volume {
                HStack(spacing: 14) {
                    Image(systemName: "speaker.fill")
                    Slider(value: Binding(get: { volume }, set: { tv.setVolume($0) }), in: 0...100) { Text("TV volume") }
                    Image(systemName: "speaker.wave.3.fill")
                }
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                QualityPicker(names: youTube.qualities, now: youTube.quality) { youTube.choose(quality: $0) }
                Button("Stop", systemImage: "stop.fill") {
                    youTube.stop()
                    dismiss()
                }
                .frame(width: 48, height: 48)
                Button("Play here", systemImage: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone", action: playHere)
                    .frame(width: 48, height: 48)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .controlSize(.large)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(.accentFill)
        .darkened()
        .task { await tv.loadVolume() }
        .onAppear { TVControls.shared.prefer(YouTubeSource.shared) }
    }

    private var status: String {
        switch youTube.remote?.state.status {
        case .advert: "Advert"
        case .loading: "Loading"
        case .paused: "Paused in YouTube"
        default: "Playing in YouTube"
        }
    }

    @ViewBuilder
    private func progress(at now: Date) -> some View {
        let duration = youTube.remote?.state.duration ?? 0
        // A live video can have no length.
        if duration > 0 {
            let position = dragged ?? youTube.remote?.position(at: now) ?? 0
            VStack(spacing: 4) {
                ScrubBar(position: position, duration: duration) { target, finished in
                    dragged = finished ? nil : target
                    if finished { youTube.seek(to: target) }
                }
                HStack {
                    Text(clock(position))
                    Spacer()
                    Text("-" + clock(duration - position))
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 40) {
            Button("Back 10 seconds", systemImage: "10.arrow.trianglehead.counterclockwise") { skip(-10) }
            Button(youTube.isPaused ? "Play" : "Pause", systemImage: youTube.isPaused ? "play.fill" : "pause.fill") { youTube.pauseOrPlay() }
                .font(.system(size: 44))
                .frame(width: 64)
                .contentTransition(.symbolEffect(.replace))
            Button("Forward 10 seconds", systemImage: "10.arrow.trianglehead.clockwise") { skip(10) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 30, weight: .semibold))
        .padding(.horizontal, 40)
        .frame(height: 100)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func skip(_ seconds: Double) { youTube.seek(to: (youTube.remote?.position(at: .now) ?? 0) + seconds) }
}

/// Links this device with YouTube's app on the TV in use, once.
struct YouTubePairing: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isBusy = false
    @State private var problem: String?
    private let tv = TVModel.shared

    var body: some View {
        NavigationStack {
            CardForm {
                Section {
                    TextField("TV code", text: $code).keyboardType(.numberPad)
                    PasteButton(payloadType: String.self) { if let first = $0.first { code = first } }
                    Button("Link") { link() }.disabled(isBusy || code.filter(\.isNumber).count < 6)
                    if let problem { Text(problem).foregroundStyle(.red) }
                } footer: {
                    Text("On \(tv.name), open YouTube, then Settings, then Link with TV code. You need to do this once for each TV, on each iPhone and iPad.")
                }
            }
            .navigationTitle("Link with YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func link() {
        guard let remote = YouTubeOnTV.shared.useCurrentTV() else { return }
        (isBusy, problem) = (true, nil)
        Task {
            do {
                try await remote.pair(code: code)
                try? await remote.connect()
                dismiss()
            } catch {
                problem = "YouTube did not take this code. Ask the TV for a new one and try again."
                EventLog.shared.add("YouTube on the TV: pairing failed, \((error as? YouTubeRemote.Problem)?.summary ?? "no answer")")
            }
            isBusy = false
        }
    }
}
