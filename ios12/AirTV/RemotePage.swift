import UIKit

/// Controls what the TV plays.
final class RemotePage: UIViewController {
    private let picture = PictureView(frame: .zero)
    private let name = UILabel(.title2, lines: 2, bold: true)
    private let detail = UILabel(.subheadline, Theme.faint)
    private let slider = UISlider()
    private let passed = UILabel(.footnote, Theme.faint)
    private let left = UILabel(.footnote, Theme.faint)
    private var toggleButton: ActionButton!
    private var listener: Listener?
    private var timer: Timer?
    private var isDragging = false
    /// Where the slider was let go, until the TV is there.
    private var target: (place: Double, time: Date)?
    /// The TV can be idle for a moment while the next video opens.
    private var idleSince: Date?
    private var tv: TV { TV.shared }

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 540, height: 640)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        view.tintColor = Theme.accent
        picture.round(12)
        name.textAlignment = .center
        detail.textAlignment = .center
        for label in [passed, left] { label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium) }
        slider.addTarget(self, action: #selector(dragged), for: .valueChanged)
        slider.addTarget(self, action: #selector(dropped), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        toggleButton = ActionButton("Pause", .filled) { _ in TV.shared.control(TV.shared.state?.status == "paused" ? "play" : "pause") }
        func row(_ buttons: [ActionButton]) -> UIStackView {
            let row = UIStackView(.horizontal, 10, buttons)
            row.distribution = .fillEqually
            return row
        }
        let close = ActionButton("Done", .plain) { [weak self] _ in self?.dismiss(animated: true) }
        let stack = UIStackView(.vertical, 16, [
            UIStackView(.horizontal, 0, [UIView(), close]), picture, name, detail, UIStackView(.horizontal, 12, [passed, slider, left], align: .center),
            row([ActionButton("−30 s") { [weak self] _ in self?.skip(-30) }, ActionButton("−10 s") { [weak self] _ in self?.skip(-10) }, toggleButton, ActionButton("+10 s") { [weak self] _ in self?.skip(10) }, ActionButton("+30 s") { [weak self] _ in self?.skip(30) }]),
            row([ActionButton("Sound") { [weak self] in self?.chooseSound($0) }, ActionButton("Subtitles") { [weak self] in self?.chooseSubtitles($0) }, ActionButton("Next") { _ in TV.shared.control("next") }]),
            row([ActionButton("Volume −") { _ in TV.shared.stepVolume(up: false) }, ActionButton("Volume +") { _ in TV.shared.stepVolume(up: true) }]),
            row([ActionButton("Play here") { [weak self] _ in self?.playHere() }, ActionButton("Stop") { [weak self] _ in
                TV.shared.stop()
                self?.dismiss(animated: true)
            }]),
        ])
        let scroller = UIScrollView()
        view.fill(with: scroller)
        scroller.add(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroller.topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: scroller.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            picture.heightAnchor.constraint(equalTo: picture.widthAnchor, multiplier: 0.42),
        ])
        listener = Listener([.tv]) { [weak self] in self?.update() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.update() }
        update()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { timer?.invalidate() }
    }

    private func update() {
        guard let state = tv.state, tv.isPlaying else {
            let since = idleSince ?? Date()
            idleSince = since
            detail.text = "Nothing is playing on \(tv.name)"
            if Date().timeIntervalSince(since) > 4, presentedViewController == nil { dismiss(animated: true) }
            return
        }
        idleSince = nil
        name.text = state.title ?? ""
        detail.text = [state.status == "buffering" || state.status == "loading" ? "Loading" : "On \(tv.name)", state.folder].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let summary = state.file.flatMap(FileID.init).flatMap(Titles.shared.catalogue.card(for:))?.summary
        picture.isHidden = summary?.backdrop == nil
        picture.show(summary?.backdrop, .wide)
        toggleButton.setTitle(state.status == "paused" ? "Play" : "Pause", for: .normal)
        guard !isDragging else { return }
        if let target, Date().timeIntervalSince(target.time) > 4 || abs(tv.livePosition - target.place) < 3 { self.target = nil }
        let place = target?.place ?? tv.livePosition
        slider.isEnabled = state.duration > 0
        slider.value = state.duration > 0 ? Float(place / state.duration) : 0
        (passed.text, left.text) = (clock(place), state.duration > 0 ? "−" + clock(state.duration - place) : "")
    }

    @objc private func dragged() {
        isDragging = true
        let (duration, place) = (tv.state?.duration ?? 0, Double(slider.value) * (tv.state?.duration ?? 0))
        (passed.text, left.text) = (clock(place), "−" + clock(duration - place))
    }

    @objc private func dropped() {
        isDragging = false
        seek(to: Double(slider.value) * (tv.state?.duration ?? 0))
    }

    private func skip(_ step: Double) { seek(to: (target?.place ?? tv.livePosition) + step) }

    private func seek(to place: Double) {
        let end = tv.state?.duration ?? 0
        let place = max(0, end > 0 ? min(place, end - 1) : place)
        target = (place, Date())
        tv.seek(to: place)
        update()
    }

    private func names(_ tracks: [Message.Track]) -> [String] {
        tracks.enumerated().map { place, track in
            let language = TrackChoice.name(of: track.language)
            let parts = [language, track.name.isEmpty ? nil : track.name, track.format].compactMap { $0 }
            return language == nil && track.name.isEmpty ? "Track \(place + 1), \(track.format)" : parts.joined(separator: ", ")
        }
    }

    private func chooseSound(_ source: UIView) {
        guard let state = tv.state else { return }
        let all = names(state.tracks.audio).enumerated().map { place, name in Choice(title: name, isChosen: place == state.audio) { TV.shared.control("audio", .number(Double(place))) } }
        choose(all.isEmpty ? "The TV does not list the sound of this video" : "Sound", from: source, all)
    }

    private func chooseSubtitles(_ source: UIView) {
        guard let state = tv.state else { return }
        func choice(_ title: String, _ value: String) -> Choice { Choice(title: title, isChosen: state.subtitle == value) { TV.shared.control("subtitle", .text(value)) } }
        var all = [choice("Off", "off")] + names(state.tracks.text).enumerated().map { choice($1, "text:\($0)") }
        if let video = state.file.flatMap(FileID.init).flatMap({ Model.shared.library.videos[$0] }) {
            all += Model.shared.library.subtitles(for: video).map { choice($0.name, "srt:\($0.id)") }
        }
        all.append(choice("Find English subtitles online", WebSubtitle.auto))
        choose("Subtitles", from: source, all)
    }

    /// Takes the video over from the TV at the same place.
    private func playHere() {
        guard let video = tv.state?.file.flatMap(FileID.init).flatMap({ Model.shared.library.videos[$0] }), let page = presentingViewController else {
            return tell("This video is not in the library on this iPad.")
        }
        let place = tv.livePosition
        tv.stop(moved: true)
        page.dismiss(animated: true) { Player.play(video, from: place, on: page) }
    }
}
