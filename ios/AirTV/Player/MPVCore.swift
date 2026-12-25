import Foundation
import Libmpv
import QuartzCore

struct PlayerTrack: Equatable, Identifiable {
    enum Kind: String { case video, audio, sub }
    var kind: Kind
    var number: Int
    var codec: String
    var language: String
    var selected: Bool
    var id: String { "\(kind.rawValue)-\(number)" }
    /// Subtitles stored as pictures, which the TV cannot show.
    var isImage: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"].contains(codec) }
}

struct PlayerSnapshot: Equatable {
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
    var failure: String?
}

/// Owns mpv. Every call to mpv runs on one queue, so the main thread never waits for it.
final class MPVCore {
    private let queue = DispatchQueue(label: "app.airtv.mpv", qos: .userInitiated)
    private let layer: MetalLayer
    private var mpv: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var snapshot = PlayerSnapshot()
    private var loadedAt = 0.0
    private var lastSample: (time: Double, position: Double)?
    private var ticks = 0
    private let onChange: (PlayerSnapshot) -> Void

    init(layer: MetalLayer, onChange: @escaping (PlayerSnapshot) -> Void) {
        self.layer = layer
        self.onChange = onChange
        queue.async { self.start() }
    }

    // MARK: Commands

    func load(_ address: String, at position: Double, loop: Bool) {
        queue.async {
            guard self.mpv != nil else { return }
            let engine = self.snapshot.engine
            self.snapshot = PlayerSnapshot()
            self.snapshot.engine = engine
            self.lastSample = nil
            self.loadedAt = Self.now
            self.set("start", position > 0 ? String(position) : "none")
            self.set("loop-file", loop ? "inf" : "no")
            self.set("pause", "no")
            self.run(["loadfile", address, "replace"])
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            self.lastSample = nil
            self.set("pause", paused ? "yes" : "no")
        }
    }

    func skip(_ seconds: Double) {
        queue.async {
            self.lastSample = nil
            self.run(["seek", String(seconds), "relative+exact"])
        }
    }

    func select(_ kind: PlayerTrack.Kind, number: Int?) {
        let name = kind == .audio ? "aid" : "sid"
        queue.async { self.set(name, number.map(String.init) ?? "no") }
    }

    /// iOS does not allow drawing in the background, so the picture is switched off there.
    /// Waits briefly, because iOS may stop the app soon after this returns.
    func setPictureEnabled(_ enabled: Bool) {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.set("vid", enabled ? "auto" : "no")
            done.signal()
        }
        if !enabled { _ = done.wait(timeout: .now() + 0.5) }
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

        #if targetEnvironment(simulator)
        let decoder = "no"
        #else
        let decoder = "videotoolbox"
        #endif
        let options = [
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("gpu-context", "moltenvk"),
            ("hwdec", decoder),
            ("keep-open", "yes"),
            ("target-colorspace-hint", "yes"),
            ("cache", "yes"),
            ("demuxer-max-bytes", "150MiB"),
            ("video-rotate", "no"),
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
        ticks += 1
        if snapshot.loaded, ticks % 4 == 0 {
            snapshot.height = Int(number("video-params/h") ?? 0)
            snapshot.decoder = string("hwdec-current") ?? ""
            snapshot.tracks = readTracks()
        }
        measureStall()
        onChange(snapshot)
    }

    private func measureStall() {
        guard snapshot.startTime != nil, !snapshot.paused else {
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
            }
        }
        lastSample = (time, snapshot.position)
    }

    private func readEvents() {
        while let mpv, let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_FILE_LOADED:
                snapshot.loaded = true
            case MPV_EVENT_PLAYBACK_RESTART:
                if snapshot.startTime == nil { snapshot.startTime = Self.now - loadedAt }
                lastSample = nil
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
