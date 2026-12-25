import MediaPlayer
import UIKit

/// Lets Control Centre, the lock screen and the volume buttons work the TV.
///
/// iOS gives these only to an app that plays sound, so this plays silence while a video is on the TV. That also keeps AirTV
/// running, and connected to the TV, while the device is locked.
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

    private static let pauseLimit: TimeInterval = 30 * 60
    /// How far one press of a volume button moves the TV's volume, which goes from 0 to 100.
    private static let step = 2.0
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

    /// Call this whenever the TV's state changes, and when a video opens or closes on this device.
    func update() {
        let tv = TVModel.shared
        let isPaused = tv.state?.status == "paused"
        if !isPaused { pausedSince = nil } else if pausedSince == nil { pausedSince = .now }
        let hasRested = pausedSince.map { Date.now.timeIntervalSince($0) > Self.pauseLimit } ?? false
        guard tv.isPlaying, !PlayerModel.shared.isInUse, !hasRested else { return stop() }
        if !isOn { start() }
        guard isOn, let state = tv.state else { return }
        let place = "On \(tv.name)"
        if let video = tv.video {
            nowPlaying.update(video, place: place, position: tv.livePosition, duration: state.duration, isPlaying: !isPaused)
        } else {
            nowPlaying.update(title: state.title ?? "Video", place: place, position: tv.livePosition, duration: state.duration, isPlaying: !isPaused)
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
        let tv = TVModel.shared
        nowPlaying.start(.init(
            play: { tv.control("play") },
            // The silence plays on while the TV is paused, so Control Centre takes AirTV to be playing and sends another pause.
            pause: { tv.control(tv.state?.status == "paused" ? "play" : "pause") },
            skip: { tv.seek(to: tv.livePosition + $0) },
            seek: { tv.seek(to: $0) }
        ))
        EventLog.shared.add("TV controls: on")
        Task { await tv.loadVolume() }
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
        let count = max(1, (abs(change) * Self.presses).rounded()) * (change < 0 ? -1 : 1)
        if UIApplication.shared.applicationState == .active { presses.here += 1 } else { presses.away += 1 }
        TVModel.shared.changeVolume(by: Double(count) * Self.step)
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
