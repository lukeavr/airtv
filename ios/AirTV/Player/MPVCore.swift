import Foundation
import Libmpv
import QuartzCore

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
    var isImage: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"].contains(codec) }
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
    var decoder = ""
    var engine = ""
    var tracks: [PlayerTrack] = []
    /// Seconds from asking for the video until it played.
    var startTime: Double?
    /// Seconds the video should have been moving but was not, since it started.
    var stalled = 0.0
    /// The part of that spent waiting for more of the video to arrive.
    var waited = 0.0
    /// How many skips there were, and the total time until the picture moved again.
    var seeks = 0
    var seekTime = 0.0
    /// How fast the video arrives, in megabits a second, and how much is ready to play, in seconds.
    var speed = 0.0
    var ahead = 0.0
    /// The video has played to its end, or as far as it could be read.
    var ended = false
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
}

/// Where the picture goes.
enum PictureOutput {
    /// The whole player, drawn by the graphics chip.
    case screen
    /// Picture in picture.
    case small
    /// Nowhere, while the app is in the background.
    case none
}

/// Owns mpv. Every call to mpv runs on one queue, so the main thread never waits for it.
final class MPVCore {
    private let queue = DispatchQueue(label: "app.airtv.mpv", qos: .userInitiated)
    private let layer: MetalLayer
    private let small: SmallPicture
    private var output = PictureOutput.screen
    private var outputTurn = 0
    /// Width divided by height.
    private var shape = 16.0 / 9

    #if targetEnvironment(simulator)
    private static let (screenDecoder, memoryDecoder) = ("no", "no")
    #else
    /// The second one also copies each picture to memory, where the small window's pictures are made.
    private static let (screenDecoder, memoryDecoder) = ("videotoolbox", "videotoolbox-copy")
    #endif
    private var mpv: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var snapshot = PlayerSnapshot()
    private var loadedAt = 0.0
    private var lastSample: (time: Double, position: Double)?
    private var ticks = 0
    private var seekStart: Double?
    private let onChange: (PlayerSnapshot) -> Void

    init(layer: MetalLayer, small: SmallPicture, onChange: @escaping (PlayerSnapshot) -> Void) {
        self.layer = layer
        self.small = small
        self.onChange = onChange
        queue.async { self.start() }
    }

    // MARK: Commands

    func load(_ request: PlayerRequest, turn: Int) {
        queue.async {
            guard self.mpv != nil else { return }
            self.reset(turn)
            self.loadedAt = Self.now
            self.set("start", request.position > 0 ? String(request.position) : "none")
            self.set("alang", request.audioLanguages)
            self.set("slang", request.subtitleLanguages)
            self.set("aid", "auto")
            self.set("sid", request.subtitleLanguages.isEmpty ? "no" : "auto")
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
    }

    func seek(to position: Double) {
        queue.async {
            self.lastSample = nil
            self.seekStart = self.seekStart ?? Self.now
            self.run(["seek", String(position), "absolute+exact"])
        }
    }

    /// Adds a separate subtitle file and switches it on.
    func addSubtitle(_ link: String, title: String) {
        queue.async { self.run(["sub-add", link, "select", title]) }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.lastSample = nil
            self.set("pause", paused ? "yes" : "no")
        }
    }

    func select(_ kind: PlayerTrack.Kind, number: Int?) {
        let name = kind == .audio ? "aid" : "sid"
        queue.async { self.set(name, number.map(String.init) ?? "no") }
    }

    /// Moves the picture without touching the sound. `ready` is called when the new place shows a moving picture.
    ///
    /// iOS does not allow the graphics chip to be used in the background, so `none` waits briefly for it to stop.
    func setOutput(_ output: PictureOutput, ready: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.change(to: output, ready: ready)
            done.signal()
        }
        if output == .none { _ = done.wait(timeout: .now() + 0.5) }
    }

    private func change(to output: PictureOutput, ready: @escaping () -> Void) {
        guard output != self.output else { return }
        self.output = output
        outputTurn += 1
        // Changing the output while a picture track is on would also restart the sound.
        set("vid", "no")
        switch output {
        case .none: return
        case .small:
            small.begin(aspect: number("video-params/aspect") ?? shape, firstPicture: ready)
            set("vo", "libmpv")
            set("hwdec", Self.memoryDecoder)
        case .screen:
            set("vo", "gpu-next")
            set("hwdec", Self.screenDecoder)
        }
        set("vid", "auto")
        if output == .screen { waitForScreen(turn: outputTurn, tries: 50, ready) }
    }

    private func waitForScreen(turn: Int, tries: Int, _ ready: @escaping () -> Void) {
        guard turn == outputTurn else { return }
        if tries == 0 || string("vo-configured") == "yes" {
            // The first picture follows a moment after mpv has set up the screen.
            queue.asyncAfter(deadline: .now() + 0.08) { if turn == self.outputTurn { ready() } }
        } else {
            queue.asyncAfter(deadline: .now() + 0.02) { self.waitForScreen(turn: turn, tries: tries - 1, ready) }
        }
    }

    /// Gives the small window something to show from the start: the current picture, or black in the right shape.
    func prepareSmallPicture(black: Bool) {
        queue.async {
            guard self.output == .screen, let mpv = self.mpv else { return }
            self.shape = self.number("video-params/aspect") ?? self.shape
            if black { return self.small.show(nil, width: Int(self.shape * 1000), height: 1000, stride: 0) }
            var result = mpv_node()
            var arguments: [UnsafePointer<CChar>?] = (["screenshot-raw", "subtitles"] as [String]).map { UnsafePointer(strdup($0)) }
            arguments.append(nil)
            defer { arguments.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
            guard mpv_command_ret(mpv, &arguments, &result) >= 0 else { return }
            defer { mpv_free_node_contents(&result) }
            guard result.format == MPV_FORMAT_NODE_MAP, let list = result.u.list?.pointee else { return }
            var (width, height, stride) = (0, 0, 0)
            var data: UnsafeRawPointer?
            for index in 0..<Int(list.num) {
                guard let key = list.keys[index] else { continue }
                let value = list.values[index]
                switch String(cString: key) {
                case "w": width = Int(value.u.int64)
                case "h": height = Int(value.u.int64)
                case "stride": stride = Int(value.u.int64)
                case "data": data = value.u.ba.map { UnsafeRawPointer($0.pointee.data) }
                default: break
                }
            }
            if let data, width > 0, height > 0 { self.small.show(data, width: width, height: height, stride: stride) }
        }
    }

    // MARK: Setup

    private func start() {
        guard let handle = mpv_create() else {
            snapshot.failure = "The player could not start"
            onChange(snapshot)
            return
        }
        mpv = handle
        var window = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &window)

        let options = [
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            ("hwdec", Self.screenDecoder),
            ("keep-open", "yes"),
            ("target-colorspace-hint", "yes"),
            ("cache", "yes"),
            ("demuxer-max-bytes", "150MiB"),
            // Carries on by itself after a short break in the connection.
            ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5"),
            // Subtitles that are not in the wanted language stay off.
            ("subs-fallback", "no"),
            // Separate subtitle files are read as UTF-8, or as Windows-1252 if that fails.
            ("sub-codepage", "cp1252"),
            ("video-rotate", "no"),
            // Without this, mpv mixes its sound with other apps. They would keep playing, and Control Centre would not show the video.
            ("audio-exclusive", "yes"),
            // Drawing programs made for one video are kept, so that the next one starts sooner.
            ("gpu-shader-cache", "yes"),
            ("gpu-shader-cache-dir", URL.cachesDirectory.appending(path: "shaders").path(percentEncoded: false)),
            // Used only for the small pictures, where speed matters more.
            ("sws-scaler", "fast-bilinear"),
            ("sid", "no"),
        ]
        for (name, value) in options where mpv_set_option_string(handle, name, value) < 0 {
            snapshot.failure = "The player refused the setting \(name)"
        }
        guard mpv_initialize(handle) >= 0 else {
            snapshot.failure = "The player could not start"
            onChange(snapshot)
            return
        }
        snapshot.engine = string("mpv-version") ?? ""
        if !small.attach(to: handle) { snapshot.failure = "Picture in picture could not be prepared" }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    // MARK: Reading state

    private func tick() {
        readEvents()
        snapshot.position = number("time-pos") ?? 0
        snapshot.duration = number("duration") ?? 0
        snapshot.paused = string("pause") == "yes"
        snapshot.buffering = string("paused-for-cache") == "yes"
        snapshot.ended = snapshot.startTime != nil && string("eof-reached") == "yes"
        ticks += 1
        if snapshot.loaded, ticks % 4 == 0 {
            snapshot.height = Int(number("video-params/h") ?? 0)
            snapshot.decoder = string("hwdec-current") ?? ""
            snapshot.tracks = readTracks()
            snapshot.speed = (number("cache-speed") ?? 0) * 8 / 1_000_000
            snapshot.ahead = number("demuxer-cache-duration") ?? 0
        }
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
            case MPV_EVENT_FILE_LOADED:
                snapshot.loaded = true
                snapshot.tracks = readTracks()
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
        return mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0 ? value : nil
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
