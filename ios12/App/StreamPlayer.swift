import AVKit
import UIKit

/// Plays TorBox's own stream with Apple's player, which iOS 12 can also show in a small window over other apps.
final class StreamPlayer: NSObject, AVPlayerViewControllerDelegate {
    private static var current: StreamPlayer?

    private let screen = AVPlayerViewController()
    private let player: AVPlayer
    private let label = UILabel()
    private let name: String
    private weak var parent: UIViewController?
    private var timer: Timer?
    private var openedAt = ProcessInfo.processInfo.systemUptime
    private var startedAt: Double?
    private var isDone = false
    private var isSmall = false
    private var codecs = "?"
    private var watch: NSKeyValueObservation?

    static func play(_ link: URL, name: String, over parent: UIViewController) {
        current?.finish()
        let new = StreamPlayer(link, name: name, parent: parent)
        current = new
        new.start(link)
    }

    private init(_ link: URL, name: String, parent: UIViewController) {
        player = AVPlayer(url: link)
        (self.name, self.parent) = (name, parent)
        super.init()
    }

    private func start(_ link: URL) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        screen.player = player
        screen.delegate = self
        screen.allowsPictureInPicturePlayback = true
        screen.modalPresentationStyle = .fullScreen
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        label.backgroundColor = UIColor(white: 0, alpha: 0.6)
        readCodecs(link)
        parent?.present(screen, animated: true) {
            if let over = self.screen.contentOverlayView {
                self.label.translatesAutoresizingMaskIntoConstraints = false
                over.addSubview(self.label)
                NSLayoutConstraint.activate([
                    self.label.topAnchor.constraint(equalTo: over.topAnchor, constant: 90),
                    self.label.leadingAnchor.constraint(equalTo: over.leadingAnchor, constant: 12),
                ])
            }
            self.player.play()
        }
        watch = player.currentItem?.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let error = item.error as NSError?
            DispatchQueue.main.async { self?.fail("\(error?.domain ?? "?") \(error?.code ?? 0)") }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// The stream's list names its formats, such as hvc1 for HEVC and avc1 for H.264.
    private func readCodecs(_ link: URL) {
        URLSession.shared.dataTask(with: link) { [weak self] data, response, _ in
            let text = data.map { String(decoding: $0.prefix(200_000), as: UTF8.self) } ?? ""
            let found = text.components(separatedBy: "CODECS=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { self?.codecs = found.isEmpty ? "not named, HTTP \(status)" : Set(found).sorted().joined(separator: " / ") }
        }.resume()
    }

    private var format: String {
        let kinds = (player.currentItem?.tracks ?? []).compactMap { track -> String? in
            guard let source = track.assetTrack, source.mediaType == .video, let format = source.formatDescriptions.first else { return nil }
            let code = CMFormatDescriptionGetMediaSubType(format as! CMFormatDescription)
            return String(decoding: (0..<4).map { UInt8((code >> ((3 - $0) * 8)) & 0xFF) }, as: UTF8.self)
        }
        let size = player.currentItem?.presentationSize ?? .zero
        return "\(kinds.first ?? "?") \(Int(size.width))x\(Int(size.height)), listed as \(codecs)"
    }

    private func tick() {
        // The small window closed for good, or the screen was closed.
        if !isSmall, startedAt != nil || isDone, screen.presentingViewController == nil { return finish() }
        let now = ProcessInfo.processInfo.systemUptime
        if startedAt == nil {
            if player.currentTime().seconds > 0.2 { startedAt = now } else if screen.presentingViewController == nil, now - openedAt > 3 {
                Report.add("\(name): closed before it started, after \(Int(now - openedAt)) s")
                return finish()
            }
        }
        let events = player.currentItem?.accessLog()?.events ?? []
        let dropped = events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) }
        let stalls = events.reduce(0) { $0 + max(0, $1.numberOfStalls) }
        let started = startedAt.map { String(format: "started after %.1f s", $0 - openedAt) } ?? "opening, \(Int(now - openedAt)) s"
        label.text = " \(format) \n \(started), dropped \(dropped), stalls \(stalls), memory \(Report.memory) MB, \(Report.heat) \(isDone ? "\n In the report " : "")"
        if let start = startedAt, !isDone, now - start >= 60 {
            isDone = true
            Report.add(String(
                format: "%@: %@, %@, dropped %d, stalls %d, moved %.1f s in %.1f s, memory %d MB, %@",
                name, format, started, dropped, stalls, player.currentTime().seconds, now - start, Report.memory, Report.heat
            ))
        }
    }

    private func fail(_ reason: String) {
        guard !isDone else { return }
        isDone = true
        Report.add("\(name): could not be played, \(reason), \(format)")
        label.text = " This stream could not be played. \(reason) "
    }

    private func finish() {
        timer?.invalidate()
        watch = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if Self.current === self { Self.current = nil }
    }

    // MARK: Small window

    func playerViewControllerDidStartPictureInPicture(_ controller: AVPlayerViewController) { Report.add("\(name): small window opened") }

    func playerViewControllerWillStartPictureInPicture(_ controller: AVPlayerViewController) { isSmall = true }

    func playerViewController(_ controller: AVPlayerViewController, failedToStartPictureInPictureWithError error: Error) {
        isSmall = false
        Report.add("\(name): small window did not open, \((error as NSError).code)")
    }

    func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) { isSmall = false }

    func playerViewController(
        _ controller: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        guard screen.presentingViewController == nil, let parent = parent else { return done(true) }
        parent.present(screen, animated: false) { done(true) }
    }
}
