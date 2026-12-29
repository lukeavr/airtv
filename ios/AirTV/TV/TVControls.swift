import MediaPlayer
import UIKit

/// Lets Control Centre, the lock screen and the volume buttons work the TV, YouTube's app on it, or the other iPhone or iPad that plays.
///
/// iOS gives these only to an app that plays sound, so this plays silence while a video is there. That also keeps AirTV
/// running, and connected, while the device is locked.
@MainActor
final class TVControls {
    static let shared = TVControls()

    private let nowPlaying = NowPlaying()
    private var silence: AVAudioPlayer?
    private var volumeWatch: NSKeyValueObservation?
    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
    private var volumeBefore: Float?
    private var lastVolume: Float = 0
    private var isCentring = false
    private var centring: Task<Void, Never>?
    /// For the report: how often the buttons were used, and how often the volume could not be put back.
    private var presses = (here: 0, away: 0, stuck: 0)
    private var pausedSince: Date?
    /// Another app has taken the sound. AirTV asks for it again only when it comes back on screen.
    private var hasGivenWay = false

    /// What the buttons work now.
    private var source: (any PlaybackSource)?
    /// Everything that played at the last look, by its ID.
    private var known: [String] = []

    private static let pauseLimit: TimeInterval = 30 * 60
    private static let presses: Float = 16
    private static let middle: Float = 0.5

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                guard TVControls.shared.isOn else { return }
                TVControls.shared.hasGivenWay = true
                TVControls.shared.stop()
            }
        }
    }

    var isOn: Bool { silence != nil }

    /// Call this when the app comes back on screen.
    func returned() {
        hasGivenWay = false
        update()
        if isOn { centre() }
    }

    /// The buttons work this one from now on, because its remote was opened.
    func prefer(_ wanted: any PlaybackSource) {
        guard wanted.isPlaying else { return }
        use(wanted)
        update()
    }

    private func use(_ new: (any PlaybackSource)?) {
        guard new?.sourceID != source?.sourceID else { return }
        (source, pausedSince) = (new, nil)
        if isOn, let new { Task { await new.loadVolume() } }
    }

    /// Call this whenever the state of the TV or of another device changes, and when a video opens or closes on this device.
    func update() {
        let sources: [any PlaybackSource] = OtherDevices.shared.sources + [YouTubeSource.shared]
        let playing = sources.filter { $0.isPlaying }
        let new = playing.filter { !known.contains($0.sourceID) }
        known = playing.map { $0.sourceID }
        // What started last counts. When that ends, something else can still play.
        if let latest = new.last {
            use(latest)
        } else if !known.contains(source?.sourceID ?? "") {
            use(playing.last)
        }
        let isPaused = source?.state?.status == "paused"
        if !isPaused { pausedSince = nil } else if pausedSince == nil { pausedSince = .now }
        let hasRested = pausedSince.map { Date.now.timeIntervalSince($0) > Self.pauseLimit } ?? false
        // Without this, a video that starts on another device would stop YouTube's page here.
        guard let source, !PlayerModel.shared.isInUse, !YouTubeHere.shared.isPlaying, !hasRested else { return stop() }
        if !isOn { start() }
        guard isOn, let state = source.state else { return }
        let place = "On \(source.name)"
        if let video = source.video {
            nowPlaying.update(video, place: place, position: source.livePosition, duration: state.duration, isPlaying: !isPaused)
        } else {
            nowPlaying.update(title: state.title ?? "Video", place: place, position: source.livePosition, duration: state.duration, isPlaying: !isPaused)
        }
    }

    private func start() {
        let session = AVAudioSession.sharedInstance()
        // Music that was already playing on this device goes on, and keeps Control Centre.
        guard !hasGivenWay, !session.isOtherAudioPlaying, (try? session.setActive(true)) != nil,
              let player = try? AVAudioPlayer(data: Self.silentSound) else { return }
        player.numberOfLoops = -1
        guard player.play() else { return }
        silence = player
        nowPlaying.start(.init(
            play: { [weak self] in self?.source?.control("play") },
            // The silence plays on while the video is paused, so Control Centre takes AirTV to be playing and sends another pause.
            pause: { [weak self] in
                guard let source = self?.source else { return }
                source.control(source.state?.status == "paused" ? "play" : "pause")
            },
            skip: { [weak self] in if let source = self?.source { source.seek(to: source.livePosition + $0) } },
            seek: { [weak self] in self?.source?.seek(to: $0) }
        ))
        EventLog.shared.add("TV controls: on, \(source?.symbol ?? "")")
        if let source { Task { await source.loadVolume() } }
        watchVolume(session)
    }

    private func stop() {
        guard isOn else { return }
        silence?.stop()
        silence = nil
        nowPlaying.stop()
        volumeWatch = nil
        centring?.cancel()
        isCentring = false
        if presses.here + presses.away > 0 {
            EventLog.shared.add("TV volume: \(presses.here) presses in AirTV, \(presses.away) outside it, not put back \(presses.stuck) times")
        }
        if let volumeBefore { setVolume(volumeBefore) }
        volumeBefore = nil
        volumeView.removeFromSuperview()
        EventLog.shared.add("TV controls: off")
        if !PlayerModel.shared.isInUse { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Volume buttons

    /// The buttons change this device's volume, which nobody hears. Each change is passed on to the TV, and the volume goes back
    /// to the middle so that there is always room for another press.
    private func watchVolume(_ session: AVAudioSession) {
        volumeBefore = session.outputVolume
        lastVolume = session.outputVolume
        presses = (0, 0, 0)
        volumeView.isAccessibilityElement = false
        volumeView.accessibilityElementsHidden = true
        volumeWatch = session.observe(\.outputVolume, options: .new) { session, _ in
            let volume = session.outputVolume
            Task { @MainActor in TVControls.shared.volumeChanged(to: volume) }
        }
        // The slider inside needs a moment before it works.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if isOn { centre() }
        }
    }

    private func volumeChanged(to volume: Float) {
        guard isOn else { return }
        let change = volume - lastVolume
        lastVolume = volume
        if isCentring, abs(volume - Self.middle) < 0.01 {
            isCentring = false
            return
        }
        guard change != 0 else { return }
        let count = max(1, Int((abs(change) * Self.presses).rounded())) * (change < 0 ? -1 : 1)
        if UIApplication.shared.applicationState == .active { presses.here += 1 } else { presses.away += 1 }
        source?.changeVolume(presses: count)
        centre()
    }

    private func centre() {
        guard abs(lastVolume - Self.middle) > 0.01 else { return }
        isCentring = true
        setVolume(Self.middle)
        centring?.cancel()
        centring = Task {
            // iOS can ignore this while AirTV is not on screen. The next press then counts from where the volume is.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, isCentring else { return }
            isCentring = false
            presses.stuck += 1
        }
    }

    private func setVolume(_ volume: Float) {
        // The slider works only inside a window, and there is none yet when AirTV started away from the screen.
        if volumeView.window == nil { window?.addSubview(volumeView) }
        let slider = volumeView.subviews.lazy.compactMap { $0 as? UISlider }.first
        slider?.setValue(volume, animated: false)
        slider?.sendActions(for: .valueChanged)
    }

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    // MARK: Silence

    /// One second of silence as a WAV file: mono, 16 bits, 8000 samples a second.
    private static let silentSound: Data = {
        let length: UInt32 = 16000
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add32(_ number: UInt32) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        func add16(_ number: UInt16) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF"); add32(36 + length); add("WAVEfmt ")
        add32(16); add16(1); add16(1); add32(8000); add32(16000); add16(2); add16(16)
        add("data"); add32(length)
        data.append(Data(count: Int(length)))
        return data
    }()
}
