import SwiftUI

/// Controls the video on the TV, or on another iPhone or iPad, and moves it between them.
struct RemoteView: View {
    @Environment(\.dismiss) private var dismiss
    let source: any PlaybackSource
    /// Moves what plays there to this device.
    var playHere: () -> Void
    @State private var dragged: Double?
    /// How far the screen has been pulled down.
    @State private var pull = 0.0
    @State private var skipParts: [SkipPart] = []
    /// What The Movie Database says about the next episode, when the TV plays an episode.
    @State private var nextEpisode = SkipPart.NextEpisode.unknown

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Button("Back to the library", systemImage: "chevron.down") { dismiss() }
                    .labelStyle(.iconOnly)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                Spacer()
                title.font(.subheadline.weight(.medium))
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                let caption = source.caption
                Text(caption?.title ?? "Nothing playing").font(.title.bold()).multilineTextAlignment(.center)
                if let detail = caption?.detail, !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
                if let notice = source.notice { Text(notice).font(.footnote).foregroundStyle(.secondary).padding(.top, 6) }
            }
            // The TV reports once a second. In between, the position moves by itself.
            if source.channel == nil { TimelineView(.periodic(from: .now, by: 0.25)) { _ in progress } }
            TimelineView(.periodic(from: .now, by: 1)) { _ in skipButton }
            buttons
            if let volume = source.volume {
                HStack(spacing: 14) {
                    Image(systemName: "speaker.fill")
                    Slider(value: Binding(get: { volume }, set: { source.setVolume($0) }), in: 0...100) { Text("Volume") }
                    Image(systemName: "speaker.wave.3.fill")
                }
                .foregroundStyle(.secondary)
            }
            bottomRow
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TitleArt(path: art) }
        .foregroundStyle(.white)
        .darkened()
        .tint(.accentFill)
        .disabled(source.isReconnecting)
        .contentShape(.rect)
        .offset(y: pull)
        .gesture(pullDown)
        .accessibilityAction(.escape) { dismiss() }
        .presentationBackground(.clear)
        .onAppear { TVControls.shared.prefer(source) }
        .task { await source.loadVolume() }
        .task(id: skipKey) {
            skipParts = []
            nextEpisode = .unknown
            guard let video = source.video, let duration = source.state?.duration else { return }
            let parts = await SkipTimes.shared.parts(of: video, duration: duration)
            if !Task.isCancelled { skipParts = parts }
            guard let episode = episodePlace(of: video) else { return }
            let result = await EpisodeLookup.nextResult(episode.show, episode.place, using: TitleStore.shared)
            guard !Task.isCancelled else { return }
            switch result {
            case .known(let place): nextEpisode = place == nil ? .no : .yes
            case .unknown: nextEpisode = .unknown
            }
        }
    }

    /// The picture of the title that the TV plays, when this device knows it.
    private var art: String? {
        let summary = source.video.flatMap { TitleStore.shared.card(of: $0) }?.summary
        return summary?.backdrop ?? summary?.poster
    }

    /// Pulling the screen down closes it. The video plays on, and the bars for position and volume keep their own drags.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { drag in
                guard pull > 0 || drag.translation.height > abs(drag.translation.width) else { return }
                pull = max(0, drag.translation.height)
            }
            .onEnded { drag in
                guard pull > 0 else { return }
                if drag.translation.height > 140 || drag.predictedEndTranslation.height > 420 {
                    dismiss()
                } else {
                    withAnimation(.snappy) { pull = 0 }
                }
            }
    }

    /// Changes with the video, when its length becomes known, and when this device learns which video it is.
    private var skipKey: String { "\(source.state?.file ?? "") \(Int(source.state?.duration ?? 0)) \(source.video?.id.description ?? "")" }

    @ViewBuilder
    private var skipButton: some View {
        let next = source.video.map { TitleStore.shared.next(after: $0) } ?? .nothing
        let episode = source.video.map { isEpisode(of: $0) } ?? false
        if let part = SkipPart.current(skipParts, at: source.livePosition),
           let label = part.label(before: next, isEpisode: episode, nextEpisode: nextEpisode) {
            Button(label, systemImage: "forward.end.fill") {
                if part.leads(to: next, isEpisode: episode, nextEpisode: nextEpisode) { source.control("next") } else { source.seek(to: part.end) }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        } else if episode, nextEpisode == .yes {
            Button("Next episode", systemImage: "forward.end.fill") { source.control("next") }
                .buttonStyle(.glass)
                .controlSize(.large)
        }
    }

    /// The show and episode the TV's video is, when it is a single episode of a title this device knows.
    private func episodePlace(of video: Video) -> (show: TitleID, place: TitleCard.Place)? {
        let titles = TitleStore.shared
        if let card = titles.catalogue.card(for: video.id), !card.isCollection, let id = card.summary?.id, id.kind == .show,
           let entry = titles.catalogue.entry(for: video.id), let season = entry.season, entry.episodes.count == 1,
           let episode = entry.episodes.first {
            return (id, TitleCard.Place(season: season, episode: episode))
        }
        if let source = StremioStore.shared.source(of: video.id), let id = TitleID(source.id), id.kind == .show, source.kind == .show,
           let season = source.season, let episode = source.episode {
            return (id, TitleCard.Place(season: season, episode: episode))
        }
        return nil
    }

    /// Whether the TV's video is an episode, even when its show or episode cannot be named. Its credits always keep their
    /// button, so the button can say Skip credits.
    private func isEpisode(of video: Video) -> Bool {
        if episodePlace(of: video) != nil { return true }
        let titles = TitleStore.shared
        if let card = titles.catalogue.card(for: video.id) {
            return card.kind == .show && !card.isCollection && titles.catalogue.entry(for: video.id)?.season != nil
        }
        if let source = StremioStore.shared.source(of: video.id) {
            return source.kind == .show && source.season != nil && source.episode != nil
        }
        return false
    }

    private var progress: some View {
        let position = dragged ?? source.livePosition
        let duration = source.state?.duration ?? 0
        return VStack(spacing: 4) {
            ScrubBar(position: position, duration: duration) { target, finished in
                dragged = finished ? nil : target
                if finished { source.seek(to: target) }
            }
            HStack {
                Text(clock(position)).accessibilityIdentifier("tvPosition")
                Spacer()
                Text("-" + clock(duration - position))
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var isPaused: Bool { source.state?.status == "paused" }

    private var buttons: some View {
        HStack(spacing: 40) {
            if source.channel == nil {
                Button("Back 10 seconds", systemImage: "10.arrow.trianglehead.counterclockwise") { source.seek(to: source.livePosition - 10) }
            }
            Button(isPaused ? "Play" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill") { source.control(isPaused ? "play" : "pause") }
                .font(.system(size: 44))
                .frame(width: 64)
                .contentTransition(.symbolEffect(.replace))
            if source.channel == nil {
                Button("Forward 10 seconds", systemImage: "10.arrow.trianglehead.clockwise") { source.seek(to: source.livePosition + 10) }
            } else {
                Button("Back to live", systemImage: "dot.radiowaves.left.and.right") { source.control("live") }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 30, weight: .semibold))
        .padding(.horizontal, 40)
        .frame(height: 100)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// The name of the device that plays. With several TVs, it also changes which one is connected.
    @ViewBuilder
    private var title: some View {
        if source is TVModel {
            TVMenu(showsName: true)
        } else {
            Label(source.isReconnecting ? "Reconnecting" : source.name, systemImage: source.symbol)
        }
    }

    /// Where the video plays, in words, with the sound and subtitles beside it. The others are icons only, with their names kept for VoiceOver.
    private var bottomRow: some View {
        VStack(spacing: 20) {
            MoveMenu(source: source, playHere: playHere)
            HStack(spacing: 28) {
                if source.channel == nil {
                    audioMenu
                    subtitlesMenu
                }
                QualityMenu(source: source)
                Button("Stop", systemImage: "stop.fill") {
                    source.stop()
                    dismiss()
                }
                .accessibilityLabel("Stop")
                .frame(width: 48, height: 48)
                .contentShape(.rect)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .controlSize(.large)
            .frame(minHeight: 44)
        }
    }

    /// The tracks the TV has, or one Track 1 when it has told none yet. Always opens while the remote is up.
    private var audioMenu: some View {
        let audio = source.state?.tracks.audio ?? []
        return Menu {
            Picker("Audio", selection: Binding(get: { source.state?.audio ?? 0 }, set: { source.control("audio", .number(Double($0))) })) {
                if audio.isEmpty {
                    Text("Track 1").tag(0)
                } else {
                    ForEach(audio.indices, id: \.self) { Text(name(audio[$0], $0)).tag($0) }
                }
            }
        } label: {
            Label("Audio", systemImage: "waveform")
        }
        .accessibilityLabel("Audio")
        .frame(width: 48, height: 48)
        .contentShape(.rect)
    }

    /// Off and any subtitle the TV has or the file carries. Always opens while the remote is up.
    private var subtitlesMenu: some View {
        let text = source.state?.tracks.text ?? []
        let files = source.video.map { AppModel.shared.library.subtitles(for: $0) } ?? []
        let now = source.state?.subtitle ?? "off"
        let web = WebSubtitle(now)
        return Menu {
            Picker("Subtitles", selection: Binding(get: { source.state?.subtitle ?? "off" }, set: { source.control("subtitle", .text($0)) })) {
                Text("Off").tag("off")
                ForEach(text.indices, id: \.self) { Text(name(text[$0], $0)).tag("text:\($0)") }
                ForEach(files, id: \.id) { Text($0.name).tag("srt:\($0.id)") }
                if now == WebSubtitle.auto {
                    Text("Finding English subtitles…").tag(now)
                } else if web != nil {
                    Text("English, found online").tag(now)
                }
            }
            if let web {
                // The menu stays open, so that the words can be moved a few steps while they are read.
                Group {
                    Button("Show subtitles earlier", systemImage: "minus") { move(web, by: -WebSubtitle.step) }
                    Button("Show subtitles later", systemImage: "plus") { move(web, by: WebSubtitle.step) }
                }
                .menuActionDismissBehavior(.disabled)
            } else if now != WebSubtitle.auto {
                Button("Find English subtitles", systemImage: "magnifyingglass") { source.control("subtitle", .text(WebSubtitle.auto)) }
            }
        } label: {
            Label("Subtitles", systemImage: "captions.bubble")
        }
        .accessibilityLabel("Subtitles")
        .frame(width: 48, height: 48)
        .contentShape(.rect)
    }

    private func move(_ subtitle: WebSubtitle, by seconds: Double) {
        var moved = subtitle
        moved.shift += seconds
        source.control("subtitle", .text(moved.text))
    }

    private func name(_ track: Message.Track, _ place: Int) -> String {
        let parts = [TrackChoice.name(of: track.language), track.name].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Track \(place + 1)" : parts.joined(separator: ", ")
    }
}

/// Shows what is on the TV, or on another iPhone or iPad, while browsing.
struct PlayingBar: View {
    let source: any PlaybackSource
    var open: () -> Void

    var body: some View {
        if source.isPlaying, let state = source.state {
            HStack(spacing: 14) {
                Button(action: open) {
                    HStack(spacing: 14) {
                        Image(systemName: source.symbol).frame(width: 24).foregroundStyle(Color.accentLine)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(source.playingName ?? "Video").lineLimit(1)
                            Text(source.isReconnecting ? "Reconnecting" : "On \(source.name)").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .accessibilityHint("Opens the remote")
                Button(state.status == "paused" ? "Play" : "Pause", systemImage: state.status == "paused" ? "play.fill" : "pause.fill") {
                    source.control(state.status == "paused" ? "play" : "pause")
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .frame(height: 60)
            .frame(maxWidth: 560)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }
}
