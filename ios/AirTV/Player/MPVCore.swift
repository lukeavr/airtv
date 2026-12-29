import AVFoundation
import VideoEngine

struct PlayerTrack: Equatable, Identifiable {
    enum Kind: String { case video, audio, sub }
    var kind: Kind
    var number: Int
    var codec: String
    var language: String
    var title: String
    /// A separate subtitle file.
    var isExternal: Bool
    var selected: Bool
    var id: String { "\(kind.rawValue)-\(number)" }
    /// Subtitles stored as pictures, which the TV cannot show.
    var isImage: Bool { HandoffPlan.imageSubtitles.contains(codec) }
}

struct PlayerSnapshot: Equatable {
    /// Which load or stop this belongs to, so that a late reading of the previous video can be ignored.
    var turn = 0
    var position = 0.0
    var duration = 0.0
    var paused = false
    var buffering = false
    var loaded = false
    var height = 0
    /// Pictures a second, and how HDR is stored: `pq`, `hlg`, or something else for a normal picture.
    var rate = 0.0
    var gamma = ""
    var decoder = ""
    var engine = ""
    var tracks: [PlayerTrack] = []
    var chapters: [VideoChapter] = []
    /// Seconds from asking for the video until it played.
    var startTime: Double?
    /// When each step of opening the video happened, in seconds.
    var steps: [String] = []
    /// Seconds the video should have been moving but was not, since it started.
    var stalled = 0.0
    /// The part of that spent waiting for more of the video to arrive.
    var waited = 0.0
    /// How many skips there were, and the total time until the picture moved again.
    var seeks = 0
    var seekTime = 0.0
    /// How often the video chip was asked for again.
    var chipReturns = 0
    /// How fast the video arrives, in megabits a second, and how much is ready to play, in seconds.
    var speed = 0.0
    var ahead = 0.0
    /// The video has played to its end, or as far as it could be read.
    var ended = false
    /// How often a part of a live stream, or its list of parts, did not arrive since it started.
    var missed = 0
    var failure: String?
}

/// What to play, and how to start it.
struct PlayerRequest {
    var link: String
    var position: Double
    var audioLanguages: String
    /// Empty when subtitles start switched off.
    var subtitleLanguages: String
    var paused = false
    /// A live stream has no length, although the player counts one.
    var isLive = false
}

/// Owns mpv. Every call to mpv runs on one queue, so the main thread never waits for it.
final class MPVCore {
    private let queue = DispatchQueue(label: "app.airtv.mpv", qos: .userInitiated)
    /// Shows the video in the app and in the small window, so that moving between them changes nothing here.
    private let layer: AVSampleBufferDisplayLayer

    /// An Apple TV stops when subtitles are drawn into the picture, so there they lie over it.
    #if os(tvOS) || targetEnvironment(simulator)
    private static let drawsSubtitles = false
    #else
    private static let drawsSubtitles = true
    #endif
    #if targetEnvironment(simulator)
    private static let decoder = "no"
    #else
    private static let decoder = "videotoolbox"
    #endif
    private var mpv: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var snapshot = PlayerSnapshot()
    private var loadedAt = 0.0
    private var lastSample: (time: Double, position: Double)?
    private var ticks = 0
    private var isLive = false
    private var seekStart: Double?
    /// The video chip has decoded this video, so it can again.
    private var hasUsedChip = false
    /// How often to try to go back to the video chip after iOS has taken it away, and when to try next.
    private var chipTries = 0
    private var chipTryAt = 0.0
    /// Until when a paused picture may need the chip too, because it has just come back on the screen.
    private var isSeenUntil = 0.0
    private let onChange: (PlayerSnapshot) -> Void

    init(layer: AVSampleBufferDisplayLayer, onChange: @escaping (PlayerSnapshot) -> Void) {
        self.layer = layer
        self.onChange = onChange
        queue.async { self.start() }
    }

    // MARK: Commands

    func load(_ request: PlayerRequest, turn: Int) {
        queue.async {
            guard self.mpv != nil else { return }
            // What is left of the last video must not count for this one.
            self.readEvents()
            self.reset(turn)
            self.isLive = request.isLive
            self.loadedAt = Self.now
            self.set("start", request.position > 0 ? String(request.position) : "none")
            // An exact start has to download and decode everything since the last whole picture, which takes seconds. Starting with that
            // picture is almost immediate, and only a few seconds earlier. A paused start has to meet the TV, so that one is exact.
            self.set("hr-seek", request.paused ? "default" : "no")
            self.set("alang", request.audioLanguages)
            self.set("slang", request.subtitleLanguages)
            self.set("aid", "auto")
            self.set("sid", request.subtitleLanguages.isEmpty ? "no" : "auto")
            self.line(shift: 0, speed: 1)
            // A live stream comes in small parts without a known size. FFmpeg would take the end of each for a break, and wait seconds before the next.
            // It only asks again when a request gets no answer at all.
            self.set("stream-lavf-o", request.isLive ? Self.liveRetries : Self.reconnects)
            self.set("demuxer-lavf-o", request.isLive ? Self.liveOptions : "")
            // One request that never gets an answer would hold up the whole stream, for a minute by default.
            self.set("network-timeout", request.isLive ? "4" : "60")
            self.set("pause", request.paused ? "yes" : "no")
            self.run(["loadfile", request.link, "replace"])
        }
    }

    /// Lets go of the video and its connection.
    func stop(turn: Int, done: @escaping () -> Void) {
        queue.async {
            self.run(["stop"])
            self.readEvents()
            self.reset(turn)
            done()
        }
    }

    private func reset(_ turn: Int) {
        let engine = snapshot.engine
        snapshot = PlayerSnapshot()
        snapshot.engine = engine
        snapshot.turn = turn
        lastSample = nil
        seekStart = nil
        hasUsedChip = false
    }

    func seek(to position: Double) {
        queue.async {
            self.lastSample = nil
            self.seekStart = self.seekStart ?? Self.now
            self.run(["seek", String(position), "absolute+exact"])
        }
    }

    /// Adds a separate subtitle file and switches it on. Its times are multiplied by `speed`, and then `shift` seconds are added.
    func addSubtitle(_ link: String, title: String, shift: Double, speed: Double) {
        queue.async {
            self.line(shift: shift, speed: speed)
            self.run(["sub-add", link, "select", title])
            self.redrawIfPaused()
        }
    }

    func shiftSubtitles(to shift: Double) {
        queue.async {
            self.set("sub-delay", String(shift))
            self.redrawIfPaused()
        }
    }

    private func line(shift: Double, speed: Double) {
        set("sub-delay", String(shift))
        set("sub-speed", String(speed))
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.lastSample = nil
            self.set("pause", paused ? "yes" : "no")
            // Locking takes the video chip away. Without it, HDR colours are washed out, so it comes back before the picture moves.
            if !paused { self.wantChip() }
        }
    }

    func select(_ kind: PlayerTrack.Kind, number: Int?) {
        let name = kind == .audio ? "aid" : "sid"
        queue.async {
            // Only a subtitle found online is moved.
            if kind == .sub { self.line(shift: 0, speed: 1) }
            self.set(name, number.map(String.init) ?? "no")
            if kind == .sub { self.redrawIfPaused() }
        }
    }

    /// Call this when the picture can be seen again. iOS may have taken the video chip away, and a paused picture has to be drawn again.
    func refresh() {
        queue.async {
            self.isSeenUntil = Self.now + 3
            if !self.wantChip() { self.redrawIfPaused() }
        }
    }

    @discardableResult
    private func wantChip() -> Bool {
        (chipTries, chipTryAt) = (6, 0)
        return regainChip()
    }

    private func regainChip() -> Bool {
        guard hasUsedChip, chipTries > 0, Self.now >= chipTryAt, string("hwdec-current") == "no" else { return false }
        chipTries -= 1
        chipTryAt = Self.now + 1.5
        snapshot.chipReturns += 1
        set("hwdec", "no")
        set("hwdec", Self.decoder)
        return true
    }

    /// The layer shows new pictures only. Going to the same place makes one, from what has already arrived.
    private func redrawIfPaused() {
        guard snapshot.startTime != nil, string("pause") == "yes", let position = number("time-pos") else { return }
        run(["seek", String(position), "absolute+exact"])
    }

    // MARK: Setup

    /// Carries on by itself after a short break in the connection.
    private static let reconnects = "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5"

    private static let liveRetries = "reconnect_on_network_error=1,reconnect_on_http_error=5xx,reconnect_delay_max=4"
    /// Starts six parts of about 2 seconds behind the newest one, instead of three, so that more is ready when the connection drops.
    /// A list without new parts is read again. FFmpeg would take the stream as finished after three times.
    private static let liveOptions = "live_start_index=-6,max_reload=1000"

    private func start() {
        guard let handle = mpv_create() else {
            snapshot.failure = "The player could not start"
            onChange(snapshot)
            return
        }
        mpv = handle
        var window = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &window)

        var options = [
            ("vo", "avfoundation"),
            // Draws subtitles into the picture, so that the small window shows them too. The simulator cannot do this.
            ("avfoundation-composite-osd", Self.drawsSubtitles ? "yes" : "no"),
            ("hwdec", Self.decoder),
            ("keep-open", "yes"),
            // This player does not know which certificates iOS trusts, so the usual list comes with the app.
            ("tls-verify", "yes"),
            ("tls-ca-file", Bundle.main.path(forResource: "cacert", ofType: "pem") ?? ""),
            ("cache", "yes"),
            ("demuxer-max-bytes", "150MiB"),
            ("stream-lavf-o", Self.reconnects),
            // Subtitles that are not in the wanted language stay off.
            ("subs-fallback", "no"),
            // Separate subtitle files are read as UTF-8, or as Windows-1252 if that fails.
            ("sub-codepage", "cp1252"),
            ("video-rotate", "no"),
            // Without this, mpv mixes its sound with other apps. They would keep playing, and Control Centre would not show the video.
            ("audio-exclusive", "yes"),
            ("sid", "no"),
        ]
        #if os(tvOS)
        // HDR goes to the TV as it is. The sound of a TV arrives later than that of an iPad, so more of it is kept ready.
        options += [("target-colorspace-hint", "yes"), ("ao", "audiounit"), ("audio-buffer", "0.5")]
        #endif
        for (name, value) in options where mpv_set_option_string(handle, name, value) < 0 {
            snapshot.failure = "The player refused the setting \(name)"
        }
        guard mpv_initialize(handle) >= 0 else {
            snapshot.failure = "The player could not start"
            onChange(snapshot)
            return
        }
        snapshot.engine = string("mpv-version") ?? ""
        // Only the times of a few steps are kept. The messages themselves can hold links.
        mpv_request_log_messages(handle, "v")
        mpv_set_wakeup_callback(handle, { context in
            guard let context else { return }
            let core = Unmanaged<MPVCore>.fromOpaque(context).takeUnretainedValue()
            core.queue.async { core.wake() }
        }, Unmanaged.passUnretained(self).toOpaque())

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    // MARK: Reading state

    /// The start of a video and the end of a skip are passed on at once.
    private func wake() {
        let (started, seeks) = (snapshot.startTime != nil, snapshot.seeks)
        readEvents()
        if (snapshot.startTime != nil) != started || snapshot.seeks != seeks { tick() }
    }

    /// Steps of opening a video, by how mpv's message about them begins. Each jump is a new connection.
    private static let steps = [
        "Trying demuxers": "connected", "stream level seek": "jump", "All headers are parsed": "headers",
        "Parsing cues": "index", "execute seek": "to the saved place", "seek done": "there",
        "https: HTTP error": "refused", "https: Will reconnect": "reconnecting", "hls: Failed to open": "part missing",
    ]

    /// How mpv's messages begin when a request for a live stream fails.
    private static let misses = ["https: Will reconnect", "hls: Failed to open", "hls: Failed to reload", "hls: keepalive request failed"]

    private func note(_ step: String) {
        guard snapshot.startTime == nil, snapshot.steps.count < 30, step != "connected" || snapshot.steps.isEmpty else { return }
        snapshot.steps.append("\(step) \(String(format: "%.1f", Self.now - loadedAt))")
    }

    private func tick() {
        readEvents()
        snapshot.position = number("time-pos") ?? 0
        snapshot.duration = isLive ? 0 : number("duration") ?? 0
        snapshot.paused = string("pause") == "yes"
        snapshot.buffering = string("paused-for-cache") == "yes"
        snapshot.ended = snapshot.startTime != nil && string("eof-reached") == "yes"
        ticks += 1
        if snapshot.loaded, ticks % 4 == 0 {
            snapshot.height = Int(number("video-params/h") ?? 0)
            snapshot.rate = number("container-fps") ?? 0
            snapshot.gamma = string("video-params/gamma") ?? ""
            snapshot.decoder = string("hwdec-current") ?? ""
            if snapshot.decoder.hasPrefix("videotoolbox") { hasUsedChip = true }
            snapshot.tracks = readTracks()
            snapshot.speed = (number("cache-speed") ?? 0) * 8 / 1_000_000
            snapshot.ahead = number("demuxer-cache-duration") ?? 0
        }
        // While the device is locked the video is paused, and asking would be in vain.
        if snapshot.loaded, !snapshot.paused || Self.now < isSeenUntil { _ = regainChip() }
        measureStall()
        onChange(snapshot)
    }

    private func measureStall() {
        guard snapshot.startTime != nil, !snapshot.paused, !snapshot.ended, seekStart == nil else {
            lastSample = nil
            return
        }
        let time = Self.now
        if let last = lastSample {
            let moved = snapshot.position - last.position
            let expected = time - last.time
            // A jump back or far ahead is a loop or a skip, not a stall.
            // Small differences are only the timing of these readings.
            if moved >= 0, moved < expected + 1, expected - moved > 0.15 {
                snapshot.stalled += expected - moved
                if snapshot.buffering { snapshot.waited += expected - moved }
            }
        }
        lastSample = (time, snapshot.position)
    }

    private func readEvents() {
        while let mpv, let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_LOG_MESSAGE:
                guard snapshot.startTime == nil || isLive, let text = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee.text else { break }
                let message = String(cString: text)
                if snapshot.startTime != nil {
                    if Self.misses.contains(where: message.hasPrefix) { snapshot.missed += 1 }
                    break
                }
                if let step = Self.steps.first(where: { message.hasPrefix($0.key) }) { note(step.value) }
            case MPV_EVENT_FILE_LOADED:
                note("open")
                snapshot.loaded = true
                snapshot.tracks = readTracks()
                snapshot.chapters = readChapters()
            case MPV_EVENT_PLAYBACK_RESTART:
                if snapshot.startTime == nil { snapshot.startTime = Self.now - loadedAt }
                lastSample = nil
                if let start = seekStart {
                    snapshot.seeks += 1
                    snapshot.seekTime += Self.now - start
                    seekStart = nil
                }
            case MPV_EVENT_END_FILE:
                let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                if let end, end.reason == MPV_END_FILE_REASON_ERROR {
                    snapshot.failure = String(cString: mpv_error_string(end.error))
                }
            default:
                break
            }
        }
    }

    private func readTracks() -> [PlayerTrack] {
        let count = Int(number("track-list/count") ?? 0)
        return (0..<count).compactMap { index in
            let base = "track-list/\(index)"
            guard let kind = string("\(base)/type").flatMap(PlayerTrack.Kind.init) else { return nil }
            return PlayerTrack(
                kind: kind,
                number: Int(number("\(base)/id") ?? 0),
                codec: string("\(base)/codec") ?? "",
                language: string("\(base)/lang") ?? "",
                title: string("\(base)/title") ?? "",
                isExternal: string("\(base)/external") == "yes",
                selected: string("\(base)/selected") == "yes"
            )
        }
    }

    private func readChapters() -> [VideoChapter] {
        let count = Int(number("chapter-list/count") ?? 0)
        return (0..<count).compactMap { index in
            number("chapter-list/\(index)/time").map { VideoChapter(start: $0, title: string("chapter-list/\(index)/title") ?? "") }
        }
    }

    // MARK: mpv helpers

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func set(_ name: String, _ value: String) {
        guard let mpv else { return }
        mpv_set_property_string(mpv, name, value)
    }

    private func string(_ name: String) -> String? {
        guard let mpv, let value = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }

    private func number(_ name: String) -> Double? {
        guard let mpv else { return nil }
        var value = 0.0
        // Turning an endless number into a whole one would end the app.
        return mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0 && value.isFinite ? value : nil
    }

    private func run(_ command: [String]) {
        guard let mpv else { return }
        var arguments: [UnsafePointer<CChar>?] = command.map { UnsafePointer(strdup($0)) }
        arguments.append(nil)
        defer { arguments.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        if mpv_command(mpv, &arguments) < 0, command.first == "loadfile" {
            snapshot.failure = "The player refused this video"
        }
    }
}
