import Foundation

// What another device sees of a video that plays here, and what its remote can do. The iPad, iPhone and Apple TV apps share this.

extension PlayerSession {
    /// `isStarting` says that the video waits for the moment to take over.
    func shared(isStarting: Bool) -> Message.State {
        let now = PlayerModel.shared.state
        let status = switch phase {
        case .opening: "loading"
        case .failed: "error"
        case .ended: "ended"
        case .playing: isStarting ? "loading" : now.paused ? "paused" : now.buffering ? "buffering" : "playing"
        }
        let track = { (track: PlayerTrack) in Message.Track(language: track.language, name: track.title, format: track.format) }
        let audio = audioTracks
        let text = subtitleTracks
        let subtitle = if let webSubtitle {
            webSubtitle.subtitle.text
        } else if isFindingSubtitles {
            WebSubtitle.auto
        } else if let subtitleFile {
            "srt:\(subtitleFile.id)"
        } else {
            text.firstIndex(where: \.selected).map { "text:\($0)" } ?? "off"
        }
        return Message.State(
            status: status, file: video.id.description, title: home.titles.name(of: video), folder: video.folderName,
            position: position, duration: duration, audio: audio.firstIndex(where: \.selected) ?? 0, subtitle: subtitle,
            tracks: .init(audio: audio.map(track), text: text.map(track)),
            source: video.id.kind == .link ? home.stremio.handoffSource(of: video.id) : nil
        )
    }

    /// Plays the next episode or video, as the button in the player does.
    func playWhatFollows() {
        if hasNextEpisode { playNextEpisode() } else { playNext(endedNext) }
    }

    /// A button on the remote of another device. Stopping is left to the caller.
    func carryOut(_ action: String, number: Double?, text: String?) {
        let player = PlayerModel.shared
        switch action {
        case "play": player.play()
        case "pause": player.pause()
        case "seek": if let number, number.isFinite { seek(to: number) }
        case "next": playWhatFollows()
        case "audio":
            let tracks = audioTracks
            if let index = number.flatMap({ Int(exactly: $0) }), tracks.indices.contains(index) { chooseAudio(tracks[index]) }
        case "subtitle": if let text { chooseSubtitle(text) }
        default: break
        }
    }

    private func chooseSubtitle(_ text: String) {
        let (kind, rest) = CarriedTracks.split(text)
        switch kind {
        case "off": chooseSubtitles(PlayerTrack?.none)
        case "text": if let index = Int(rest), subtitleTracks.indices.contains(index) { chooseSubtitles(subtitleTracks[index]) }
        case "srt": if let file = subtitleFiles.first(where: { $0.id.description == rest }) { chooseSubtitles(file) }
        case "web":
            guard let wanted = WebSubtitle(text) else { return findSubtitles() }
            if let now = webSubtitle?.subtitle, now.file == wanted.file {
                moveSubtitles(by: wanted.shift - now.shift)
            } else {
                chooseSubtitles(FoundSubtitle(subtitle: wanted, release: "", isSynced: false))
            }
        default: break
        }
    }

    /// Waits until another device reaches the place where this video was opened. When that has passed, it goes to a place just ahead of it.
    /// `playAt` is on this device's clock, in milliseconds.
    func meet(at position: Double, _ playAt: Double) async -> Bool {
        let player = PlayerModel.shared
        let expected = { position + Date.now.timeIntervalSince1970 - playAt / 1000 }
        for _ in 0..<4 {
            let wait = player.state.position - expected()
            if wait > -0.05, wait < 60 {
                try? await Task.sleep(for: .seconds(max(0, wait - Self.resumeTime)))
                break
            }
            let seeks = player.state.seeks
            seek(to: expected() + 3)
            for _ in 0..<80 where player.state.seeks == seeks { try? await Task.sleep(for: .milliseconds(50)) }
        }
        return !Task.isCancelled
    }

    /// About how long a paused video takes to make sound again.
    static let resumeTime = 0.1
}

extension PlayerSession.CarriedTracks {
    /// The sound and subtitles that were on at the other device.
    @MainActor
    init(audio: Int, subtitle: String, tracks: Message.Tracks, files: [Message.FileRef], of id: FileID) {
        self.init()
        let memory = { (track: Message.Track) in TrackMemory(language: track.language, name: track.name) }
        if tracks.audio.indices.contains(audio) { self.audio = memory(tracks.audio[audio]) }
        let (kind, rest) = Self.split(subtitle)
        switch kind {
        case "text": if let index = Int(rest), tracks.text.indices.contains(index) { subtitles = memory(tracks.text[index]) }
        case "srt": if let file = FileID(rest) { subtitleFile = .init(id: file, name: files.first { $0.file == rest }?.title ?? "") }
        case "web":
            if let subtitle = WebSubtitle(subtitle) { SubtitleFinder.shared.keep(subtitle, for: id) }
            findsSubtitles = true
        default: break
        }
    }

    @MainActor
    init(_ handoff: Message.Handoff, of id: FileID) {
        self.init(audio: handoff.audio, subtitle: handoff.subtitle, tracks: handoff.tracks, files: handoff.srt, of: id)
    }

    /// Text such as `srt:torrent:1:2`, split after its first part.
    static func split(_ text: String) -> (kind: String, rest: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }
}

extension LiveSession {
    var shared: Message.State {
        let player = PlayerModel.shared
        let status = switch phase {
        case .opening: "loading"
        case .failed: "error"
        case .ended: "ended"
        case .playing: player.state.paused ? "paused" : player.state.buffering ? "buffering" : "playing"
        }
        return Message.State(
            status: status, file: channel.file, title: channel.name, folder: "Twitch", position: 0, duration: 0, audio: 0, subtitle: "off", tracks: .init(),
            quality: quality.map { .init(names: qualities.map(\.name), now: $0.name) }
        )
    }

    /// A button on the remote of another device. Stopping is left to the caller.
    func carryOut(_ action: String, text: String?) {
        let isPaused = PlayerModel.shared.state.paused
        switch action {
        case "live": open()
        case "play": if isPaused { togglePause() }
        case "pause": if !isPaused { togglePause() }
        case "quality": if let wanted = qualities.first(where: { $0.name == text }) { choose(wanted) }
        default: break
        }
    }
}

extension Message.State {
    static let idle = Message.State(status: "idle", position: 0, duration: 0, audio: 0, subtitle: "off", tracks: .init())
}

extension Video {
    /// The video that another device hands over. One that was added a moment ago is not in the library here yet.
    @MainActor
    init?(_ handoff: Message.Handoff) {
        guard let id = FileID(handoff.file) else { return nil }
        let app = AppModel.shared
        if !handoff.link.isEmpty { app.take(link: handoff.link, for: id) }
        if let source = handoff.source { StremioStore.shared.take(source, for: id) }
        if let known = app.video(id) {
            self = known
        } else {
            self.init(
                id: id, title: handoff.title, fileName: handoff.title, size: 0, added: .now, folder: handoff.folder, folderName: handoff.folder
            )
            if id.kind != .link { Task { await app.refreshNow() } }
        }
    }
}
