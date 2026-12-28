import SwiftUI

/// One visit to the player: opens a video, chooses its tracks, saves the position and finds the next one.
@MainActor
@Observable
final class PlayerSession: Identifiable {
    enum Phase: Equatable {
        case opening, playing, ended
        case failed(String)
    }

    /// The next episode as The Movie Database lists it.
    struct EpisodeRef: Equatable, Sendable {
        var show: TitleID
        var place: TitleCard.Place
    }

    /// The sound and subtitles chosen for one video, which carry on to the next one.
    struct CarriedTracks: Equatable, Sendable {
        var audio: TrackMemory?
        /// The embedded subtitle track that was on, or nil when subtitles were off.
        var subtitles: TrackMemory?
        /// A separate subtitle file that was on.
        var subtitleFile: Library.Subtitle?
        /// What the subtitle file's name adds to the video's own name, such as "en", to find the next episode's file.
        var subtitleTag: String?
        /// Subtitles found online were on, so the next video looks for its own.
        var findsSubtitles = false

        /// Nothing about the tracks was known, so the next video uses the folder's choices instead.
        var isEmpty: Bool { audio == nil && subtitles == nil && subtitleFile == nil && !findsSubtitles }
    }

    /// The addon stream list to show for the next episode.
    struct NextStreams: Equatable, Sendable {
        var title: TitleID
        var name: String
        var place: TitleCard.Place
        var provider: String?
    }

    private(set) var video: Video
    private(set) var phase = Phase.opening
    /// Waiting for more of the video for longer than half a second.
    private(set) var isWaiting = false
    /// Why the video failed, in one word for a paired device and for the report.
    @ObservationIgnored private(set) var failureCode = ""
    private(set) var isSlow = false
    /// A separate SRT file that has been switched on.
    private(set) var subtitleFile: Library.Subtitle?
    /// The English subtitle found online that is on.
    private(set) var webSubtitle: FoundSubtitle?
    /// Every English subtitle found online for this video.
    private(set) var foundSubtitles: [FoundSubtitle] = []
    private(set) var isFindingSubtitles = false
    /// Says for a moment how the search went, when that needs saying.
    private(set) var subtitleNote: String?

    /// The intro, recap or credits playing now, when it can be skipped.
    private(set) var skippable: SkipPart?
    /// The parts of the video that can be skipped, once they have been looked up.
    private(set) var skipParts: [SkipPart] = []
    /// The skip times are still being looked up.
    private(set) var isCheckingSkips = true
    /// The Movie Database is still being asked whether this episode has a next one.
    private(set) var isCheckingNextEpisode = false
    /// What The Movie Database says about the next episode. Unknown until it has answered, or when it cannot be read.
    private(set) var nextEpisodeStatus: SkipPart.NextEpisode = .unknown
    /// The next episode as The Movie Database lists it.
    private(set) var nextEpisode: EpisodeRef?
    /// Why the next episode could not be played.
    private(set) var nextProblem: String?
    /// The addon streams to show for the next episode.
    private(set) var nextStreams: NextStreams?

    /// The video whose times have been asked for.
    @ObservationIgnored private var skipsAsked: FileID?
    /// The video whose next episode has been asked about.
    @ObservationIgnored private var nextAsked: String?
    @ObservationIgnored private var subtitleWork: Task<Void, Never>?
    @ObservationIgnored private var noteWork: Task<Void, Never>?
    @ObservationIgnored private var nextWork: Task<Void, Never>?
    /// The sound and subtitles chosen for this video, to carry on to the next one.
    @ObservationIgnored private var carried: CarriedTracks?
    @ObservationIgnored private let app = AppModel.shared
    @ObservationIgnored private let player = PlayerModel.shared
    @ObservationIgnored private var openedAt = Date.now
    #if os(tvOS)
    @ObservationIgnored private var toggledAt = Date.distantPast
    #endif
    @ObservationIgnored private var linkTime = 0.0
    @ObservationIgnored private var resumeAt = 0.0
    @ObservationIgnored private var savedAt = Date.now
    @ObservationIgnored private var waitingSince: Date?
    @ObservationIgnored private var tracksChosen = false
    @ObservationIgnored private var renewedAt: Date?
    @ObservationIgnored private var isRecovering = false
    @ObservationIgnored private let nowPlaying = NowPlaying()
    @ObservationIgnored private var openedFileAfter: Double?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var hasLeft = false
    @ObservationIgnored private let startsPaused: Bool
    @ObservationIgnored private var viewing: Viewing
    /// The player still says that the video has ended for a moment after going back from the end.
    @ObservationIgnored private var isLeavingEnd = false
    @ObservationIgnored private(set) var isClosed = false
    @ObservationIgnored private var leaving: Task<Void, Never>?

    private static let saveEvery: TimeInterval = 5
    private static let slowAfter: TimeInterval = 20

    /// `paused` opens the video and waits, so that something else can start it at the right moment.
    /// `tracks` are the sound and subtitles to start with, such as the ones chosen on the device it was handed over from.
    init(_ video: Video, from position: Double, paused: Bool = false, tracks: CarriedTracks? = nil) {
        self.video = video
        carried = tracks
        resumeAt = position
        startsPaused = paused
        viewing = Self.viewing(video)
    }

    private static func viewing(_ video: Video) -> Viewing {
        Viewing(isWatched: TitleStore.shared.catalogue.isWatched(video, AppModel.shared.positions))
    }

    var next: Video? { TitleStore.shared.following(video, limit: 1).first }
    var nextKind: SkipPart.Next { TitleStore.shared.next(after: video) }
    var subtitleFiles: [Library.Subtitle] { app.library.subtitles(for: video) }
    /// The show and episode this video is, when it is an episode.
    var episode: EpisodeRef? { episodePlace(of: video) }
    /// Whether this video is an episode of a show, even when its show or episode cannot be named.
    var isEpisode: Bool {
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
    /// The next episode can be played by its TMDB place, whether or not the library has it.
    var hasNextEpisode: Bool { episode != nil && nextEpisodeStatus == .yes }
    /// The video the end screen plays from the library: the next episode The Movie Database lists when the library has it,
    /// otherwise the next video the library has. For an episode, The Movie Database decides whether there is a next one.
    var endedNext: Video? {
        guard isEpisode else { return next }
        switch nextEpisodeStatus {
        case .yes: return nextEpisode.flatMap { libraryVersion(of: $0) }
        case .no: return nil
        case .unknown:
            // While The Movie Database is still being asked, its answer decides. When it could not be read, the library does.
            if episode != nil, isCheckingNextEpisode { return nil }
            return next
        }
    }
    /// Whether the next video is an episode.
    var endedNextIsEpisode: Bool { nextEpisodeStatus == .yes || nextKind == .episode }
    /// A button for the next episode is worth showing, either from the library or from The Movie Database's list.
    var canPlayNext: Bool { endedNext != nil || hasNextEpisode }
    /// What the next episode is called, as "Show, S1 E3 · The reef".
    var nextEpisodeName: String {
        guard let ref = nextEpisode else { return "" }
        let titles = TitleStore.shared
        let number = "S\(ref.place.season) E\(ref.place.episode)"
        let name = titles.episodeName(ref.show, ref.place).map { "\(number) · \($0)" } ?? number
        let show = titles.catalogue.cards.first { !$0.isCollection && $0.summary?.id == ref.show }?.name
            ?? titles.card(ref.show.description)?.name
            ?? StremioStore.shared.source(of: video.id)?.name
        guard let show, !show.isEmpty else { return name }
        return "\(show), \(name)"
    }
    /// Where the video is, or will be once it has opened.
    var position: Double { phase == .opening ? resumeAt : player.state.position }
    var duration: Double { player.state.duration }
    var isPlaying: Bool { phase == .playing && player.isPlaying }

    /// The show and episode a video is, from the library or from the addon it came from.
    private func episodePlace(of video: Video) -> EpisodeRef? {
        let titles = TitleStore.shared
        if let card = titles.catalogue.card(for: video.id), !card.isCollection, let id = card.summary?.id, id.kind == .show,
           let entry = titles.catalogue.entry(for: video.id), let season = entry.season, entry.episodes.count == 1,
           let episode = entry.episodes.first {
            return EpisodeRef(show: id, place: TitleCard.Place(season: season, episode: episode))
        }
        if let source = StremioStore.shared.source(of: video.id), let id = TitleID(source.id), id.kind == .show, source.kind == .show,
           let season = source.season, let episode = source.episode {
            return EpisodeRef(show: id, place: TitleCard.Place(season: season, episode: episode))
        }
        return nil
    }

    // MARK: Opening and closing

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        TraktStore.shared.opened(self)
        open(at: resumeAt, paused: startsPaused)
        nowPlaying.start(.init(
            play: { [weak self] in if self?.player.state.paused == true { self?.togglePause() } },
            pause: { [weak self] in if self?.player.state.paused == false { self?.togglePause() } },
            skip: { [weak self] in self?.seek(to: (self?.position ?? 0) + $0) },
            seek: { [weak self] in self?.seek(to: $0) }
        ))
        player.pictureInPicture.skipped = { [weak self] in self?.seek(to: (self?.position ?? 0) + $0) }
        player.pictureInPicture.closed = { [weak self] in
            if self?.player.state.paused == false { self?.togglePause() }
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func close() {
        isClosed = true
        save()
        logResult()
        work?.cancel()
        nextWork?.cancel()
        subtitleWork?.cancel()
        noteWork?.cancel()
        watcher?.cancel()
        nowPlaying.stop()
        player.pictureInPicture.stop()
        player.stop(isLast: true)
        UIApplication.shared.isIdleTimerDisabled = false
        TraktStore.shared.closed(self)
    }

    func tryAgain() {
        keepCurrentTracks()
        open(at: position)
    }

    /// Plays the next video, or another file of the same episode.
    func playNext(_ version: Video? = nil) {
        guard let next = version ?? next else { return }
        play(next)
    }

    /// Plays the next episode of this show: from the library when it has it, otherwise from the addons.
    func playNextEpisode() {
        guard let ref = nextEpisode else { return }
        if phase == .playing {
            viewing.finish()
            app.save(video, position: position, duration: duration, watched: true)
        }
        playEpisode(ref)
    }

    /// The next addon stream list was closed or chose a video.
    func dismissNextStreams() { nextStreams = nil }
    func clearNextProblem() { nextProblem = nil }

    /// Plays the video that was added for the next episode from the addons.
    func playNextEpisodeVideo(_ video: Video) {
        nextStreams = nil
        nextProblem = nil
        let tracks = currentTracks()
        if !tracks.isEmpty { carried = tracks }
        play(video, keepCarried: true)
    }

    /// Goes to the end of the part that plays now, or to the next episode when the button says so.
    func skip(_ part: SkipPart) {
        guard phase == .playing else { return }
        switch part.action(before: nextKind, isEpisode: isEpisode, nextEpisode: nextEpisodeStatus) {
        case .skip, .none: return seek(to: part.end)
        case .nextEpisode:
            // Credits can start before the part of the video from which it counts as watched.
            viewing.finish()
            app.save(video, position: position, duration: duration, watched: true)
            if nextEpisodeStatus == .yes, let nextEpisode {
                playEpisode(nextEpisode)
            } else {
                playNext()
            }
        case .nextVideo:
            viewing.finish()
            app.save(video, position: position, duration: duration, watched: true)
            playNext()
        }
    }

    /// Another file of the same episode, or the next video in the library, keeps the sound and subtitles chosen here.
    private func play(_ next: Video, keepCarried: Bool = false) {
        if !keepCarried {
            let tracks = currentTracks()
            carried = tracks.isEmpty ? nil : tracks
        }
        save()
        logResult()
        video = next
        TraktStore.shared.sync(after: 1)
        subtitleFile = nil
        leaveWebSubtitles()
        foundSubtitles = []
        viewing = Self.viewing(next)
        skipParts = []
        skippable = nil
        isCheckingSkips = true
        skipsAsked = nil
        nextAsked = nil
        nextWork?.cancel()
        isCheckingNextEpisode = false
        nextEpisodeStatus = .unknown
        nextEpisode = nil
        nextStreams = nil
        nextProblem = nil
        open(at: app.positions.start(of: next.id))
    }

    /// The next episode from the library when it has it, otherwise the addon streams to choose from.
    private func playEpisode(_ ref: EpisodeRef) {
        if let version = libraryVersion(of: ref) { return play(version) }
        // The library may know the next episode under another number, when it could not be matched to The Movie Database.
        if let next = self.next, let candidate = episodePlace(of: next), candidate.show == ref.show, candidate.place == ref.place {
            return play(next)
        }
        guard StremioStore.shared.isReady else {
            nextProblem = "The next episode is not in your library, and no Stremio addons are set up."
            return
        }
        let titles = TitleStore.shared
        let show = titles.catalogue.cards.first(where: { !$0.isCollection && $0.summary?.id == ref.show })?.name
            ?? titles.card(ref.show.description)?.name
            ?? StremioStore.shared.source(of: video.id)?.name
            ?? ""
        // Keep the tracks now, in case the player lets go of them while the stream list is open.
        let tracks = currentTracks()
        if !tracks.isEmpty { carried = tracks }
        nextStreams = NextStreams(
            title: ref.show, name: show, place: ref.place, provider: StremioStore.shared.source(of: video.id)?.provider
        )
    }

    /// The library's file for an episode: the same folder first, then the one watched last, then the largest.
    private func libraryVersion(of ref: EpisodeRef) -> Video? {
        let titles = TitleStore.shared
        var all: [Video] = []
        for card in titles.catalogue.cards where !card.isCollection && card.summary?.id == ref.show {
            all += card.versions(season: ref.place.season, episode: ref.place.episode)
        }
        // A show this library could not match to The Movie Database still numbers its own files.
        if all.isEmpty, let card = titles.catalogue.card(for: video.id), !card.isCollection, card.kind == .show {
            all = card.versions(season: ref.place.season, episode: ref.place.episode)
        }
        guard !all.isEmpty else { return nil }
        if let same = all.first(where: { $0.folder == video.folder }) { return same }
        let watched = all.compactMap { video in app.positions[video.id].map { (video, $0.changed) } }.max { $0.1 < $1.1 }?.0
        return watched ?? all.first
    }

    /// What the skip button of this part says, if it can be shown.
    func skipLabel(_ part: SkipPart) -> String? {
        part.label(before: nextKind, isEpisode: isEpisode, nextEpisode: nextEpisodeStatus)
    }

    /// The sound and subtitles chosen now, which the next video starts with.
    private func currentTracks() -> CarriedTracks {
        let audio = audioTracks.first(where: \.selected)?.memory
        var subtitles: TrackMemory?
        if subtitleFile == nil, let selected = subtitleTracks.first(where: \.selected) { subtitles = selected.memory }
        var tag: String?
        if let file = subtitleFile {
            tag = Self.subtitleTag(of: file.name, for: video.fileName)
        }
        return CarriedTracks(
            audio: audio, subtitles: subtitles, subtitleFile: subtitleFile, subtitleTag: tag, findsSubtitles: webSubtitle != nil || isFindingSubtitles
        )
    }

    /// Remembers the tracks on now, for trying the same video again.
    private func keepCurrentTracks() {
        let tracks = currentTracks()
        if !tracks.isEmpty { carried = tracks }
    }

    /// The words an SRT file adds after the video's own name, such as "en" in "Show.S01E01.en.srt".
    private static func subtitleTag(of subtitle: String, for video: String) -> String? {
        let stem = (subtitle as NSString).deletingPathExtension.lowercased()
        let name = (video as NSString).deletingPathExtension.lowercased()
        let separators = " ._-"
        let shared = stem.commonPrefix(with: name)
        guard !shared.isEmpty else { return nil }
        let rest: Substring
        if let last = shared.last, separators.contains(last) {
            rest = stem.dropFirst(shared.count)
        } else if shared == name, stem.count > name.count {
            rest = stem.dropFirst(name.count)
        } else {
            return nil
        }
        let tag = String(rest).trimmingCharacters(in: CharacterSet(charactersIn: separators))
        return tag.isEmpty ? nil : tag
    }

    private func open(at position: Double, renew: Bool = false, paused: Bool = false) {
        work?.cancel()
        resumeAt = position
        phase = .opening
        isRecovering = false
        tracksChosen = false
        waitingSince = .now
        openedAt = .now
        openedFileAfter = nil
        player.stop()
        let video = video
        let carried = self.carried
        work = Task {
            do {
                let link = try await app.link(to: video.id, renew: renew)
                guard !Task.isCancelled else { return }
                linkTime = Date.now.timeIntervalSince(openedAt)
                let tracks = app.folderTracks[video.folder]
                var audio = tracks?.audio?.language ?? app.settings.audioLanguage
                var subtitles: String
                if let carried {
                    if let wanted = carried.audio { audio = wanted.language }
                    if carried.subtitleFile != nil {
                        subtitles = ""
                    } else if let wanted = carried.subtitles {
                        subtitles = wanted.language
                    } else {
                        subtitles = ""
                    }
                } else {
                    subtitles = app.settings.subtitleLanguage
                    switch tracks?.subtitles {
                    case .off: subtitles = ""
                    case .track(let track): subtitles = track.language
                    case nil: break
                    }
                }
                player.load(PlayerRequest(
                    link: link, position: position, audioLanguages: audio, subtitleLanguages: subtitles, paused: paused
                ))
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription, code: (error as? TorBoxError)?.code ?? "link")
            }
        }
    }

    // MARK: Controls

    func togglePause() {
        #if os(tvOS)
        // One press on the remote can arrive twice: from the screen, and from the system.
        guard Date.now.timeIntervalSince(toggledAt) > 0.3 else { return }
        toggledAt = .now
        #endif
        if player.state.paused {
            player.play()
        } else {
            player.pause()
            save()
        }
    }

    func seek(to position: Double) {
        guard phase == .playing || phase == .ended else { return }
        // Stopping a second early means that Play next still appears.
        player.seek(to: min(max(0, position), max(0, duration - 1)))
        if phase == .ended {
            phase = .playing
            isLeavingEnd = true
            player.play()
        }
        savedAt = .distantPast
        jumps += 1
    }

    func leftApp() {
        hasLeft = true
        save()
        let small = player.pictureInPicture!
        guard !small.isActive else { return }
        let opensSmall = phase == .playing && small.opensOnLeaving
        guard opensSmall else { return player.pause() }
        leaving = Task {
            // The small window can open a moment after the app has left the screen. When the device was locked, it does not open.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, !small.isActive { player.pause() }
        }
    }

    func returned() {
        leaving?.cancel()
        if hasLeft { player.refresh() }
        hasLeft = false
        player.pictureInPicture.stop()
    }

    func openSmallWindow() { player.pictureInPicture.start() }

    // MARK: Moving to the TV

    /// Goes up with every skip, so that a handoff under way can follow.
    private(set) var jumps = 0
    /// The TV has taken over.
    private(set) var isOnTV = false

    func plan(forAppleTV: Bool) throws -> HandoffPlan {
        let track = { (track: PlayerTrack) in
            HandoffPlan.Track(codec: track.codec, language: track.language, name: track.title, selected: track.selected)
        }
        if forAppleTV { return HandoffPlan(audio: audioTracks.map(track), subtitles: subtitleTracks.map(track)) }
        let picture = player.state.tracks.first { $0.kind == .video && $0.selected } ?? player.state.tracks.first { $0.kind == .video }
        return try HandoffPlan(picture: picture?.codec ?? "", audio: audioTracks.map(track), subtitles: subtitleTracks.map(track))
    }

    /// `lead` is how far ahead of this device the TV should start, in seconds. Returns nil when there is nothing to hand over.
    func handoff(_ plan: HandoffPlan, lead: Double, forAppleTV: Bool) async throws -> Message.Handoff? {
        let video = video
        let link = try await app.link(to: video.id)
        guard self.video == video, phase == .playing else { return nil }
        let track = { (track: PlayerTrack) in Message.Track(language: track.language, name: track.title, format: track.format) }
        let place = player.livePosition + lead
        guard place < duration - 1 else { return nil }
        let titles = TitleStore.shared
        // A video added from an add-on keeps where it came from, so that the TV can find its skip times and next episode.
        let source = StremioStore.shared.source(of: video.id).map {
            Message.StreamSource(
                id: $0.id, name: $0.name, kind: $0.kind == .show ? .show : .movie, season: $0.season, episode: $0.episode, provider: $0.provider
            )
        }
        return Message.Handoff(
            file: video.id.description, link: link, title: titles.name(of: video), folder: video.folderName, position: place, duration: duration,
            audio: plan.audio, subtitle: subtitleForTV(plan, showsAll: forAppleTV),
            srt: subtitleFiles.map { Message.FileRef(file: $0.id.description, title: $0.name) },
            next: titles.following(video).map { Message.FileRef(file: $0.id.description, title: titles.name(of: $0)) },
            tracks: Message.Tracks(audio: audioTracks.map(track), text: subtitleTracks.filter { forAppleTV || !$0.isImage }.map(track)),
            deviceName: ThisDevice.name,
            source: source
        )
    }

    /// The TV looks for a subtitle itself when the one chosen here cannot be shown there, or is still being looked for.
    private func subtitleForTV(_ plan: HandoffPlan, showsAll: Bool) -> String {
        if let webSubtitle { return showsAll || webSubtitle.worksOnTV ? webSubtitle.subtitle.text : WebSubtitle.auto }
        if isFindingSubtitles { return WebSubtitle.auto }
        if let subtitleFile { return "srt:\(subtitleFile.id)" }
        return plan.subtitle.map { "text:\($0)" } ?? (plan.findsSubtitles ? WebSubtitle.auto : "off")
    }

    func movedToTV() {
        player.pause()
        save()
        isOnTV = true
    }

    // MARK: Tracks

    var audioTracks: [PlayerTrack] { player.state.tracks.filter { $0.kind == .audio } }
    /// Tracks inside the video. Separate files are listed on their own.
    var subtitleTracks: [PlayerTrack] { player.state.tracks.filter { $0.kind == .sub && !$0.isExternal } }

    func chooseAudio(_ track: PlayerTrack) {
        player.select(.audio, number: track.number)
        app.remember(in: video.folder) { $0.audio = track.memory }
    }

    func chooseSubtitles(_ track: PlayerTrack?) {
        player.select(.sub, number: track?.number)
        subtitleFile = nil
        leaveWebSubtitles(forget: true)
        app.remember(in: video.folder) { $0.subtitles = track.map { FolderTracks.Subtitles.track($0.memory) } ?? .off }
    }

    func chooseSubtitles(_ file: Library.Subtitle) {
        leaveWebSubtitles(forget: true)
        subtitleFile = file
        let video = video
        Task {
            do {
                let link = try await app.link(to: file.id)
                guard self.video == video, subtitleFile == file else { return }
                player.addSubtitle(link, title: file.name)
            } catch {
                if subtitleFile == file { subtitleFile = nil }
                log("Subtitle file: failed, \((error as? TorBoxError)?.code ?? "link")")
            }
        }
    }

    // MARK: Subtitles found online

    /// Looks for English subtitles and switches the best one on.
    func findSubtitles() {
        leaveWebSubtitles()
        isFindingSubtitles = true
        let video = video
        let duration = duration
        subtitleWork = Task {
            let link = try? await app.link(to: video.id)
            var found: [FoundSubtitle]?
            if let link { found = await SubtitleFinder.shared.find(for: video, link: link, duration: duration) }
            guard !Task.isCancelled, self.video == video else { return }
            isFindingSubtitles = false
            foundSubtitles = found ?? []
            guard let best = found?.first else {
                return say(found == nil ? "English subtitles could not be loaded." : "No English subtitles were found.")
            }
            chooseSubtitles(best)
            if !best.worksOnTV {
                say("These subtitles only work on this device.")
            } else if !best.isSynced {
                say("These subtitles may not be in time. Move them in the subtitles menu.")
            }
        }
    }

    func chooseSubtitles(_ found: FoundSubtitle) {
        leaveWebSubtitles()
        subtitleFile = nil
        webSubtitle = found
        // One that only works here is looked for again, because what is kept does not say so.
        SubtitleFinder.shared.keep(found.worksOnTV ? found.subtitle : nil, for: video.id)
        let video = video
        subtitleWork = Task {
            let file = try? await SubtitleFinder.shared.file(found.subtitle)
            // It can have been moved while it was on its way.
            guard !Task.isCancelled, self.video == video, let now = webSubtitle?.subtitle, now.file == found.subtitle.file else { return }
            guard let file else {
                webSubtitle = nil
                return say("English subtitles could not be loaded.")
            }
            player.addSubtitle(file, title: "English", shift: now.shift, speed: now.speed)
        }
    }

    /// Shows the subtitles found online later, or earlier when `seconds` is below zero.
    func moveSubtitles(by seconds: Double) {
        guard var found = webSubtitle else { return }
        found.subtitle.shift += seconds
        webSubtitle = found
        if found.worksOnTV { SubtitleFinder.shared.keep(found.subtitle, for: video.id) }
        player.shiftSubtitles(to: found.subtitle.shift)
    }

    private func leaveWebSubtitles(forget: Bool = false) {
        subtitleWork?.cancel()
        isFindingSubtitles = false
        webSubtitle = nil
        if forget { SubtitleFinder.shared.keep(nil, for: video.id) }
    }

    private func say(_ text: String) {
        subtitleNote = text
        noteWork?.cancel()
        noteWork = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { subtitleNote = nil }
        }
    }

    /// Switches the subtitle on that this video had before, or looks for one. Returns whether there was one.
    private func chooseKeptSubtitle() -> Bool {
        guard let kept = SubtitleFinder.shared.kept(for: video.id) else { return false }
        chooseSubtitles(foundSubtitles.first { $0.subtitle.file == kept.file }.map {
            FoundSubtitle(subtitle: kept, release: $0.release, isSynced: $0.isSynced)
        } ?? FoundSubtitle(subtitle: kept, release: "", isSynced: false))
        return true
    }

    /// English subtitles are wanted, and neither the video nor its folder has any.
    private var needsSubtitles: Bool {
        TrackChoice.same(app.settings.subtitleLanguage, "en") && app.folderTracks[video.folder]?.subtitles == nil
            && subtitleFiles.isEmpty && !subtitleTracks.contains { TrackChoice.isEnglish($0.language) }
    }

    /// The languages were given when the video was opened. This also matches the names, once they are known.
    private func chooseRememberedTracks() {
        let tracks = app.folderTracks[video.folder]
        if let carried {
            let chosenAudio = carried.audio.map { choose($0, from: audioTracks, .audio) } ?? false
            // A track that the next file does not have falls back to the folder's choice.
            if !chosenAudio, let wanted = tracks?.audio { choose(wanted, from: audioTracks, .audio) }
            if carried.findsSubtitles {
                if !chooseKeptSubtitle() { findSubtitles() }
            } else if let old = carried.subtitleFile {
                if let file = nextSubtitleFile(matching: old, tag: carried.subtitleTag) {
                    chooseSubtitles(file)
                } else if case .track(let wanted) = tracks?.subtitles {
                    choose(wanted, from: subtitleTracks, .sub)
                }
            } else if let wanted = carried.subtitles {
                // The next file does not have the subtitle track that was on, so it stays off. English is looked for online.
                if !choose(wanted, from: subtitleTracks, .sub) {
                    player.select(.sub, number: nil)
                    if !wanted.language.isEmpty, TrackChoice.isEnglish(wanted.language) { findSubtitles() }
                }
            }
            self.carried = nil
            return
        }
        if let wanted = tracks?.audio { choose(wanted, from: audioTracks, .audio) }
        if chooseKeptSubtitle() { return }
        if case .track(let wanted) = tracks?.subtitles { choose(wanted, from: subtitleTracks, .sub) }
        if needsSubtitles { findSubtitles() }
    }

    /// The next episode's subtitle file with the same language tag as the one that was on, or the only one.
    private func nextSubtitleFile(matching old: Library.Subtitle, tag: String?) -> Library.Subtitle? {
        let files = subtitleFiles
        guard !files.isEmpty else { return nil }
        if let same = files.first(where: { $0.name == old.name }) { return same }
        if let tag, !tag.isEmpty {
            let wanted = tag.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "_" || $0 == "-" }).map(String.init)
            let matches = files.filter { file in
                let stem = (file.name as NSString).deletingPathExtension.lowercased()
                let words = stem.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "_" || $0 == "-" }).map(String.init)
                return words.contains { word in
                    wanted.contains { TrackChoice.same(word, $0) || word.lowercased() == $0.lowercased() }
                }
            }
            if let match = matches.first { return match }
        }
        return files.count == 1 ? files.first : nil
    }

    /// Returns whether a matching track was found, whether or not it was already on.
    @discardableResult
    private func choose(_ wanted: TrackMemory, from tracks: [PlayerTrack], _ kind: PlayerTrack.Kind) -> Bool {
        guard let index = TrackChoice.match(wanted, in: tracks.map(\.memory)) else { return false }
        if !tracks[index].selected { player.select(kind, number: tracks[index].number) }
        return true
    }

    // MARK: Watching over the video

    private func check() {
        let state = player.state
        if !isRecovering { follow(state) }
        showWaiting(state)
        followNext()
        followSkips(state)
        if phase == .playing || phase == .ended, state.duration > 0 {
            nowPlaying.update(
                video, position: state.position, duration: state.duration, isPlaying: player.isPlaying && !state.buffering
            )
        }
    }

    /// Asks The Movie Database whether this episode has a next one, so the credits button can say Next episode or Skip credits.
    private func followNext() {
        guard let ref = episode else {
            if nextAsked != nil || nextEpisodeStatus != .unknown || nextEpisode != nil || isCheckingNextEpisode {
                nextAsked = nil
                nextWork?.cancel()
                nextWork = nil
                isCheckingNextEpisode = false
                nextEpisodeStatus = .unknown
                nextEpisode = nil
            }
            return
        }
        let key = "\(video.id) \(ref.show) \(ref.place.season) \(ref.place.episode)"
        guard nextAsked != key else { return }
        let video = video
        nextAsked = key
        nextWork?.cancel()
        isCheckingNextEpisode = true
        nextEpisodeStatus = .unknown
        nextEpisode = nil
        nextWork = Task {
            let result = await lookupNext(ref)
            guard !Task.isCancelled, self.video == video else { return }
            isCheckingNextEpisode = false
            switch result {
            case .known(let place):
                nextEpisode = place.map { EpisodeRef(show: ref.show, place: $0) }
                nextEpisodeStatus = place == nil ? .no : .yes
            case .unknown:
                nextEpisode = nil
                nextEpisodeStatus = .unknown
            }
            nextWork = nil
        }
    }

    /// Asks The Movie Database for the next episode, giving up after a few seconds so that the end screen is never held up.
    private func lookupNext(_ ref: EpisodeRef) async -> EpisodeLookup.Result {
        await withTaskGroup(of: EpisodeLookup.Result.self) { group in
            group.addTask { await EpisodeLookup.nextResult(ref.show, ref.place) }
            group.addTask {
                try? await Task.sleep(for: .seconds(8))
                return .unknown
            }
            let first = await group.next() ?? .unknown
            group.cancelAll()
            return first
        }
    }

    private func followSkips(_ state: PlayerSnapshot) {
        if phase == .playing, state.duration > 0, skipsAsked != video.id {
            (skipsAsked, skipParts, isCheckingSkips) = (video.id, [], true)
            let video = video
            Task { [video] in
                let parts = await SkipTimes.shared.parts(of: video, duration: state.duration, chapters: state.chapters)
                guard !Task.isCancelled, self.video == video else { return }
                skipParts = parts
                isCheckingSkips = false
            }
        } else if phase == .playing, state.duration <= 0, skipsAsked == nil, isCheckingSkips {
            // Without a length there is nothing to look up, so the list does not wait forever.
            isCheckingSkips = false
        }
        let part = phase == .playing && skipsAsked == video.id ? SkipPart.current(skipParts, at: state.position) : nil
        let shown: SkipPart? = part.flatMap { skipLabel($0) == nil ? nil : $0 }
        if skippable != shown { skippable = shown }
    }

    private func follow(_ state: PlayerSnapshot) {
        if state.loaded, !tracksChosen {
            tracksChosen = true
            openedFileAfter = Date.now.timeIntervalSince(openedAt)
            chooseRememberedTracks()
        }
        if phase == .opening, state.startTime != nil {
            phase = .playing
            savedAt = .now
            log("Started in \(seconds(Date.now.timeIntervalSince(openedAt))), link \(seconds(linkTime)), file open at \(seconds(openedFileAfter ?? 0)), from \(resumeAt > 0 ? "a saved place" : "the start")")
            log("Opening steps after the link: \(state.steps.joined(separator: ", "))")
        }
        if phase == .opening || phase == .playing, state.failure != nil { return recover() }
        if !state.ended { isLeavingEnd = false }
        if phase == .playing, !isLeavingEnd { viewing.moved(to: state.position, duration: state.duration) }
        if phase == .playing, state.ended, !isLeavingEnd {
            // A video that stops well before its end has lost its connection.
            if state.duration > 0, state.position < state.duration - 15 { recover() } else { finish() }
        }
        if phase == .playing, !state.paused, Date.now.timeIntervalSince(savedAt) >= Self.saveEvery { save() }
    }

    private func showWaiting(_ state: PlayerSnapshot) {
        let waits = phase == .opening || (phase == .playing && state.buffering)
        if !waits { waitingSince = nil } else if waitingSince == nil { waitingSince = .now }
        let waited = waitingSince.map { Date.now.timeIntervalSince($0) } ?? 0
        if isWaiting != (waited > 0.5) { isWaiting = waited > 0.5 }
        if isSlow != (waited > Self.slowAfter) { isSlow = waited > Self.slowAfter }
    }

    private func finish() {
        phase = .ended
        app.save(video, position: duration, duration: duration, watched: true)
        logResult()
    }

    /// A refused link is replaced once. Anything else is shown.
    private func recover() {
        keepCurrentTracks()
        let place = phase == .opening ? resumeAt : player.state.position
        let paused = player.state.paused
        let failure = player.state.failure ?? "stopped early"
        phase = .opening
        resumeAt = place
        isRecovering = true
        work?.cancel()
        work = Task {
            let recently = renewedAt.map { Date.now.timeIntervalSince($0) < 60 } ?? false
            if !recently, let link = try? await app.link(to: video.id), await TorBox.isRefused(link) {
                guard !Task.isCancelled else { return }
                log("Link refused, asking for a new one")
                renewedAt = .now
                return open(at: place, renew: true, paused: paused)
            }
            guard !Task.isCancelled else { return }
            fail("This video could not be played.", code: failure)
        }
    }

    private func fail(_ text: String, code: String) {
        player.stop()
        isRecovering = false
        failureCode = code
        phase = .failed(text)
        log("Playing failed: \(code)")
    }

    func save() {
        savedAt = .now
        guard phase == .playing, player.state.startTime != nil, duration > 0 else { return }
        resumeAt = player.state.position
        guard !viewing.keepsRecord(at: resumeAt, duration: duration) else { return }
        app.save(video, position: resumeAt, duration: duration, watched: viewing.isWatched)
    }

    private func logResult() {
        let state = player.state
        guard state.startTime != nil else { return }
        let tracks = state.tracks.map { "\($0.kind.rawValue) \($0.codec)\($0.selected ? " (on)" : "")" }.joined(separator: ", ")
        log("Played: \(state.height) lines, decoder \(state.decoder), asked for again \(state.chipReturns) times, \(tracks)")
        log("Stalled \(seconds(state.stalled)), of which \(seconds(state.waited)) waiting for the network. "
            + "Skips: \(state.seeks), \(seconds(state.seeks > 0 ? state.seekTime / Double(state.seeks) : 0)) each. "
            + "Speed \(Int(state.speed)) Mbit/s, \(Int(state.ahead)) s ready")
    }

    private func log(_ text: String) { EventLog.shared.add(text) }
}

extension PlayerTrack {
    var memory: TrackMemory { TrackMemory(language: language, name: title) }

    private static let formats = [
        "aac": "AAC", "ac3": "AC-3", "eac3": "E-AC-3", "dts": "DTS", "truehd": "TrueHD", "flac": "FLAC", "opus": "Opus", "mp3": "MP3",
        "subrip": "SRT", "ass": "ASS", "mov_text": "Text", "webvtt": "WebVTT", "hdmv_pgs_subtitle": "PGS", "dvd_subtitle": "DVD",
    ]

    var format: String { Self.formats[codec] ?? codec.uppercased() }

    var menuName: String {
        let language = TrackChoice.name(of: language)
        let parts = [language, title.isEmpty ? nil : title, format].compactMap { $0 }
        return language == nil && title.isEmpty ? "Track \(number), \(format)" : parts.joined(separator: ", ")
    }
}
