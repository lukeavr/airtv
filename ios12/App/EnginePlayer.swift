import AVFoundation
import MobileVLCKit
import UIKit

/// Plays a video on this iPad with VLC's engine, and counts how many of its pictures were shown, a minute at a time.
final class EnginePlayer: UIViewController {
    private struct Sample {
        var wall: Double
        var position: Double
        var shown: Int
        var lost: Int
        var soundLost: Int
    }

    private static let length = 60.0
    /// HEVC seemed to get better after a while in test app 0.1, so one minute is not enough.
    private static let minutes = 4

    private let link: URL
    private let hint: String
    private let isApple: Bool
    private let transfer: Int
    private let player = VLCMediaPlayer()
    private var media: VLCMedia?
    private let picture = UIView()
    private let label = UILabel()
    private let bar = UIStackView()
    private var timer: Timer?
    private let openedAt = ProcessInfo.processInfo.systemUptime
    private var startedAt: Double?
    private var measureFrom: Double?
    private var first: Sample?
    private var minute = 1
    private var result = ""
    private var hasFailed = false
    private let log = DecoderLog()

    init(link: URL, hint: String, isApple: Bool, transfer: Int) {
        (self.link, self.hint, self.isApple, self.transfer) = (link, hint, isApple, transfer)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(picture)

        label.numberOfLines = 0
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        label.backgroundColor = UIColor(white: 0, alpha: 0.6)
        view.addSubview(label)

        bar.spacing = 12
        bar.distribution = .fillEqually
        for (title, action) in [
            ("Close", #selector(close)), ("Pause", #selector(pause)), ("Back 10 s", #selector(back)), ("On 5 min", #selector(jump)),
            ("Measure again", #selector(again)),
        ] {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.setTitleColor(.white, for: .normal)
            button.backgroundColor = UIColor(white: 0.2, alpha: 0.8)
            button.layer.cornerRadius = 8
            button.addTarget(self, action: action, for: .touchUpInside)
            bar.addArrangedSubview(button)
        }
        view.addSubview(bar)
        picture.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))

        for item in [label, bar] { item.translatesAutoresizingMaskIntoConstraints = false }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
            bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            bar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            bar.heightAnchor.constraint(equalToConstant: 44),
        ])
        begin()
    }

    private func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        VLCLibrary.shared().loggers = [log]
        let media: VLCMedia? = VLCMedia(url: link)
        media?.addOption(":network-caching=3000")
        let fixes = AirTVFixEngine()
        if fixes < 2 { Report.add("The video engine took only \(fixes) of 2 changes") }
        AirTVSetUsesAppleHEVC(isApple)
        AirTVSetTransfer(Int32(transfer))
        if isApple {
            // Lets Apple's decoder work without the chip, and asks it for 8-bit pictures, which this iPad's graphics chip can show.
            media?.addOption(":no-videotoolbox-hw-decoder-only")
            media?.addOption(":videotoolbox-cvpx-chroma=420v")
        }
        self.media = media
        player.media = media
        player.drawable = picture
        player.play()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        timer?.invalidate()
        VLCLibrary.shared().loggers = nil
        player.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: Buttons

    @objc private func close() {
        // Without a result, say what was seen, so that a black screen leaves a trace.
        if !hasFailed, minute == 1, result.isEmpty {
            let sample = self.sample()
            let start = startedAt.map { "started after \(seconds($0 - openedAt))" } ?? "never started"
            Report.add([
                "Here, \(mode): closed after \(seconds(now - openedAt)), \(start)", format, colors, "shown \(sample.shown), lost \(sample.lost)", log.notes,
                "memory \(Report.memory) MB",
            ].joined(separator: ", "))
        }
        dismiss(animated: true)
    }

    @objc private func pause() {
        if player.isPlaying { player.pause() } else { player.play() }
        restart()
    }

    @objc private func back() { move(by: -10) }
    @objc private func jump() { move(by: 300) }

    @objc private func again() { restart() }

    @objc private func toggle() {
        bar.isHidden.toggle()
        label.isHidden = bar.isHidden
    }

    private func move(by step: Int32) {
        let end = media?.length.intValue ?? 0
        let place = max(0, player.time.intValue + step * 1000)
        guard end == 0 || place < end else { return }
        player.time = VLCTime(int: place)
        restart()
    }

    private func restart() {
        guard startedAt != nil else { return }
        (first, result, minute) = (nil, "", 1)
        measureFrom = now + 5
    }

    // MARK: Measuring

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var mode: String { isApple ? "Apple's decoder" : "VLC's decoder" }
    private var colors: String {
        let name = transfer == AirTVTransferPQ ? "HDR10" : transfer == AirTVTransferHLG ? "HLG" : "ordinary"
        return "colors \(name)" + (name == "ordinary" ? "" : AirTVConversions() > 0 ? " converted" : " NOT converted")
    }
    private func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }

    private func sample() -> Sample {
        let numbers = media?.statistics
        return Sample(
            wall: now, position: Double(player.time.intValue) / 1000, shown: Int(numbers?.displayedPictures ?? 0),
            lost: Int(numbers?.lostPictures ?? 0), soundLost: Int(numbers?.lostAudioBuffers ?? 0)
        )
    }

    private func tick() {
        let sample = self.sample()
        if startedAt == nil, sample.shown > 0, sample.position > 0 {
            startedAt = now
            // The first seconds are never even, so they do not count.
            measureFrom = now + 5
        }
        if startedAt == nil, !hasFailed, player.state == .error || player.state == .ended {
            hasFailed = true
            result = "This video could not be played."
            Report.add("Here, \(mode): could not be played, \(hint)")
        }
        if let from = measureFrom, sample.wall >= from, player.isPlaying {
            if first == nil { first = sample }
            if let first = first, sample.wall - first.wall >= Self.length { finish(first, sample) }
        }
        let progress = first.map { "Measuring minute \(minute) of \(Self.minutes): \(Int(sample.wall - $0.wall)) of 60 s" } ?? (measureFrom == nil ? "" : "Measuring starts in a moment")
        label.text = [
            " \(format)  \(startedAt == nil ? "opening, \(seconds(now - openedAt))" : "started after \(seconds(startedAt! - openedAt))") ",
            " Shown \(sample.shown), lost \(sample.lost), memory \(Report.memory) MB, \(Report.heat), \(colors) ",
            result.isEmpty ? nil : " \(result) ", progress.isEmpty ? nil : " \(progress) ",
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private func finish(_ first: Sample, _ last: Sample) {
        let time = last.wall - first.wall
        let shown = last.shown - first.shown
        let moved = last.position - first.position
        var words = "\(shown) pictures in \(Int(time)) s"
        if let rate = rate {
            let share = Double(shown) / (rate * time) * 100
            let verdict = share >= 97 && moved >= time * 0.97 ? "smooth" : share >= 85 && moved >= time * 0.9 ? "some stutter" : "stutters"
            words = "\(verdict), \(Int(share.rounded()))% of the pictures shown (\(shown) of \(Int(rate * time)))"
        }
        result = "Result of minute \(minute): \(words)"
        Report.add([
            "Here, \(mode), minute \(minute): \(words)", format, colors, "moved \(seconds(moved)) in \(seconds(time))", "lost \(last.lost - first.lost)",
            "sound lost \(last.soundLost - first.soundLost)", "started after \(seconds((startedAt ?? openedAt) - openedAt))",
            log.notes, "memory \(Report.memory) MB", Report.heat,
        ].joined(separator: ", "))
        if minute < Self.minutes {
            minute += 1
            self.first = last
        } else {
            (measureFrom, self.first) = (nil, nil)
        }
    }

    private var track: [String: Any]? {
        (media?.tracksInformation as? [[String: Any]])?.first { $0[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeVideo }
    }

    private func whole(_ name: String) -> Int { (track?[name] as? NSNumber)?.intValue ?? 0 }

    /// Pictures a second, when the file says so.
    private var rate: Double? {
        let (top, bottom) = (whole(VLCMediaTracksInformationFrameRate), whole(VLCMediaTracksInformationFrameRateDenominator))
        guard top > 0, bottom > 0 else { return nil }
        let rate = Double(top) / Double(bottom)
        return (5...130).contains(rate) ? rate : nil
    }

    private var format: String {
        guard track != nil else { return hint }
        let code = UInt32(truncatingIfNeeded: whole(VLCMediaTracksInformationCodec))
        let name = String(decoding: (0..<4).map { UInt8((code >> ($0 * 8)) & 0xFF) }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        let decoder = log.decoder
        return [
            name, "profile \(whole(VLCMediaTracksInformationCodecProfile))",
            "\(whole(VLCMediaTracksInformationVideoWidth))x\(whole(VLCMediaTracksInformationVideoHeight))",
            rate.map { String(format: "%.3f a second", $0) } ?? "unknown rate", "decoder \(decoder.isEmpty ? "?" : decoder)",
        ].joined(separator: " ")
    }
}

/// Listens for which decoder VLC chose and what went wrong. Only known phrases are kept, because the messages can hold links.
final class DecoderLog: NSObject, VLCLogging {
    var level = VLCLogLevel(rawValue: 3)!

    private static let phrases = [
        "picture is too late", "late frames, dropping", "5 seconds of late video", "Failed to adapt decoder format to display",
        "failed to create video output", "Failed to create video converter", "Failed to convert", "Too high level of recursion",
        "failed to enable threaded decoding", "pic_holder_wait timed out", "device doesn't support HEVC", "vt decoder failure",
        "video format description creation failed", "using frame thread mode", "using slice thread mode",
    ]

    /// VLC writes from its own threads.
    private let lock = NSLock()
    private var name = ""
    private var seen: [String: Int] = [:]

    var decoder: String {
        lock.lock()
        defer { lock.unlock() }
        return name
    }

    var notes: String {
        lock.lock()
        defer { lock.unlock() }
        return seen.isEmpty ? "VLC noted nothing" : "VLC noted " + seen.sorted { $0.key < $1.key }.map { "\"\($0.key)\" \($0.value) times" }.joined(separator: ", ")
    }

    func handleMessage(_ message: String, logLevel level: VLCLogLevel, context: VLCLogContext?) {
        let start = "using video decoder module \""
        let phrase = Self.phrases.first { message.contains($0) }
        let isDecoder = message.hasPrefix(start)
        guard isDecoder || phrase != nil else { return }
        lock.lock()
        if isDecoder { name = String(message.dropFirst(start.count).prefix { $0 != "\"" }) }
        if let phrase = phrase { seen[phrase, default: 0] += 1 }
        lock.unlock()
    }
}
