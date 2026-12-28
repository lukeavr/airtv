import SwiftUI

/// Controls the video on the TV.
struct RemoteView: View {
    @Environment(\.dismiss) private var dismiss
    var playHere: (Video, Double) -> Void
    var playChannelHere: (TwitchChannel) -> Void
    @State private var dragged: Double?
    /// How far the screen has been pulled down.
    @State private var pull = 0.0
    @State private var skipParts: [SkipPart] = []
    /// What The Movie Database says about the next episode, when the TV plays an episode.
    @State private var nextEpisode = SkipPart.NextEpisode.unknown
    private let tv = TVModel.shared

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Button("Back to the library", systemImage: "chevron.down") { dismiss() }
                    .labelStyle(.iconOnly)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                Spacer()
                TVMenu(showsName: true).font(.subheadline.weight(.medium))
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                let caption = tv.caption
                Text(caption?.title ?? "Nothing playing").font(.title.bold()).multilineTextAlignment(.center)
                if let detail = caption?.detail, !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
                if let notice = tv.notice { Text(notice).font(.footnote).foregroundStyle(.secondary).padding(.top, 6) }
            }
            // The TV reports once a second. In between, the position moves by itself.
            if tv.channel == nil { TimelineView(.periodic(from: .now, by: 0.25)) { _ in progress } }
            TimelineView(.periodic(from: .now, by: 1)) { _ in skipButton }
            buttons
            if let volume = tv.volume {
                HStack(spacing: 14) {
                    Image(systemName: "speaker.fill")
                    Slider(value: Binding(get: { volume }, set: { tv.setVolume($0) }), in: 0...100) { Text("TV volume") }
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
        .disabled(tv.isReconnecting)
        .contentShape(.rect)
        .offset(y: pull)
        .gesture(pullDown)
        .accessibilityAction(.escape) { dismiss() }
        .presentationBackground(.clear)
        .task { await tv.loadVolume() }
        .task(id: skipKey) {
            skipParts = []
            nextEpisode = .unknown
            guard let video = tv.video, let duration = tv.state?.duration else { return }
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
        let summary = tv.video.flatMap { TitleStore.shared.catalogue.card(for: $0.id) }?.summary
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
    private var skipKey: String { "\(tv.state?.file ?? "") \(Int(tv.state?.duration ?? 0)) \(tv.video?.id.description ?? "")" }

    @ViewBuilder
    private var skipButton: some View {
        let next = tv.video.map { TitleStore.shared.next(after: $0) } ?? .nothing
        let episode = tv.video.map { isEpisode(of: $0) } ?? false
        if let part = SkipPart.current(skipParts, at: tv.livePosition),
           let label = part.label(before: next, isEpisode: episode, nextEpisode: nextEpisode) {
            Button(label, systemImage: "forward.end.fill") {
                if part.leads(to: next, isEpisode: episode, nextEpisode: nextEpisode) { tv.control("next") } else { tv.seek(to: part.end) }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        } else if episode, nextEpisode == .yes {
            Button("Next episode", systemImage: "forward.end.fill") { tv.control("next") }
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
        let position = dragged ?? tv.livePosition
        let duration = tv.state?.duration ?? 0
        return VStack(spacing: 4) {
            ScrubBar(position: position, duration: duration) { target, finished in
                dragged = finished ? nil : target
                if finished { tv.seek(to: target) }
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

    private var isPaused: Bool { tv.state?.status == "paused" }

    private var buttons: some View {
        HStack(spacing: 40) {
            if tv.channel == nil {
                Button("Back 10 seconds", systemImage: "10.arrow.trianglehead.counterclockwise") { tv.seek(to: tv.livePosition - 10) }
            }
            Button(isPaused ? "Play" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill") { tv.control(isPaused ? "play" : "pause") }
                .font(.system(size: 44))
                .frame(width: 64)
                .contentTransition(.symbolEffect(.replace))
            if tv.channel == nil {
                Button("Forward 10 seconds", systemImage: "10.arrow.trianglehead.clockwise") { tv.seek(to: tv.livePosition + 10) }
            } else {
                Button("Back to live", systemImage: "dot.radiowaves.left.and.right") { tv.control("live") }
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 30, weight: .semibold))
        .padding(.horizontal, 40)
        .frame(height: 100)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    /// The four controls along the bottom, always all four. Icon only, with the names kept for VoiceOver and the tests.
    private var bottomRow: some View {
        HStack(spacing: 12) {
            if tv.channel == nil {
                audioMenu
                subtitlesMenu
            }
            Button("Stop", systemImage: "stop.fill") {
                tv.stop()
                dismiss()
            }
            .accessibilityLabel("Stop")
            .frame(width: 48, height: 48)
            .contentShape(.rect)
            Button("Play here", systemImage: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone") {
                if let channel = tv.channel { playChannelHere(channel) } else if let video = tv.video { playHere(video, tv.livePosition) }
            }
            .disabled(tv.video == nil && tv.channel == nil)
            .accessibilityLabel("Play here")
            .frame(width: 48, height: 48)
            .contentShape(.rect)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .controlSize(.large)
        .frame(minHeight: 44)
    }

    /// The tracks the TV has, or one Track 1 when it has told none yet. Always opens while the remote is up.
    private var audioMenu: some View {
        let audio = tv.state?.tracks.audio ?? []
        return Menu {
            Picker("Audio", selection: Binding(get: { tv.state?.audio ?? 0 }, set: { tv.control("audio", .number(Double($0))) })) {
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
        let text = tv.state?.tracks.text ?? []
        let files = tv.video.map { AppModel.shared.library.subtitles(for: $0) } ?? []
        let now = tv.state?.subtitle ?? "off"
        let web = WebSubtitle(now)
        return Menu {
            Picker("Subtitles", selection: Binding(get: { tv.state?.subtitle ?? "off" }, set: { tv.control("subtitle", .text($0)) })) {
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
                Button("Find English subtitles", systemImage: "magnifyingglass") { tv.control("subtitle", .text(WebSubtitle.auto)) }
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
        tv.control("subtitle", .text(moved.text))
    }

    private func name(_ track: Message.Track, _ place: Int) -> String {
        let parts = [TrackChoice.name(of: track.language), track.name].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "Track \(place + 1)" : parts.joined(separator: ", ")
    }
}

/// Shows what is on the TV while browsing.
struct TVBar: View {
    var open: () -> Void
    private let tv = TVModel.shared

    var body: some View {
        if tv.isPlaying, let state = tv.state {
            HStack(spacing: 14) {
                Button(action: open) {
                    HStack(spacing: 14) {
                        Image(systemName: "tv").foregroundStyle(Color.accentLine)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tv.playingName ?? "Video").lineLimit(1)
                            Text(tv.isReconnecting ? "Reconnecting" : "On \(tv.name)").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .accessibilityHint("Opens the remote")
                Button(state.status == "paused" ? "Play" : "Pause", systemImage: state.status == "paused" ? "play.fill" : "pause.fill") {
                    tv.control(state.status == "paused" ? "play" : "pause")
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
