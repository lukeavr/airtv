import AVFoundation
import MobileVLCKit
import UIKit

/// Plays a video on this iPad with VLC's engine.
final class PlayerPage: UIViewController {
    private enum Phase { case opening, playing, ended, failed }

    private var video: Video
    private var wantedStart: Double?
    /// Each video has its own, because the one before it is still stopping when the next one opens.
    private var player = VLCMediaPlayer()
    /// Where the player draws.
    private var stage = UIView()
    private var media: VLCMedia?
    private var prepared: Player.Prepared?
    private var phase = Phase.opening
    private var viewing = Viewing(isWatched: false)
    private var isWanted = true
    private var hasChosenTracks = false
    private var subtitleFile: Library.Subtitle?
    private var retries = 0
    private var opened = Date()
    private var startTook: Double?
    private var resumeAt = 0.0
    private var lastPlace = -1.0
    private var lastMoved = Date()
    private var savedAt = Date()
    private var barsSince = Date()
    private var isDragging = false
    /// Where a skip goes, until the player is there.
    private var target: (place: Double, time: Date)?
    /// Changes with every video, so that answers for an earlier one are left alone.
    private var number = 0
    private var timer: Timer?
    private var tokens: [NSObjectProtocol] = []
    private var log: DecoderLog { .shared }

    /// Stopping waits for VLC's threads, and those can wait for the main thread. So it never happens there, or the app would freeze.
    private static let closer = DispatchQueue(label: "app.airtv.closer", qos: .userInitiated)

    private let picture = UIView()
    private let top = UIStackView(.horizontal, 10)
    private let bottom = UIView()
    private let middle = UIStackView(.horizontal, 36, align: .center)
    private let name = UILabel(.headline, .white, lines: 2)
    private let message = UILabel(.title3, .white, lines: 0)
    private let spinner = UIActivityIndicatorView(style: .whiteLarge)
    private let slider = UISlider()
    private let passed = UILabel(.footnote, .white)
    private let left = UILabel(.footnote, .white)
    private var toggleButton: ActionButton!
    private var nextButton: ActionButton!
    private var soundButton: ActionButton!
    private var subtitleButton: ActionButton!
    private var creditsButton: ActionButton!

    init(_ video: Video, from place: Double?) {
        (self.video, wantedStart) = (video, place)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: The page

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.tintColor = Theme.accent
        view.fill(with: picture)
        buildBars()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let double = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        double.numberOfTapsRequired = 2
        tap.require(toFail: double)
        picture.addGestureRecognizer(tap)
        picture.addGestureRecognizer(double)

        try? AVAudioSession.sharedInstance().setActive(true)
        UIApplication.shared.isIdleTimerDisabled = true
        let fixes = AirTVFixEngine()
        if fixes < 2 { EventLog.shared.add("Player: the video engine took only \(fixes) of 2 changes") }
        DecoderLog.start()
        let center = NotificationCenter.default
        tokens = [
            // The picture cannot be drawn there, and iOS would close the app for trying.
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.save() },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.pause() },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue { self?.pause() }
            },
            // The headphones were taken out.
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            },
        ]
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        begin()
    }

    private func buildBars() {
        for bar in [top, bottom] {
            let shade = UIView()
            shade.backgroundColor = UIColor(white: 0, alpha: 0.55)
            bar.insertSubview(shade, at: 0)
            shade.frame = bar.bounds
            shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        soundButton = ActionButton("Sound", .overVideo) { [weak self] in self?.chooseSound($0) }
        subtitleButton = ActionButton("Subtitles", .overVideo) { [weak self] in self?.chooseSubtitles($0) }
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        top.isLayoutMarginsRelativeArrangement = true
        top.layoutMargins = UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        for item in [ActionButton("Close", .overVideo) { [weak self] _ in self?.close() }, name, soundButton!, subtitleButton!] { top.addArrangedSubview(item) }
        if TV.shared.paired != nil { top.addArrangedSubview(ActionButton("Play on TV", .overVideo) { [weak self] _ in self?.moveToTV() }) }

        toggleButton = ActionButton("Pause", .overVideo) { [weak self] _ in self?.toggle() }
        toggleButton.widthAnchor.constraint(equalToConstant: 110).isActive = true
        for item in [ActionButton("−10 s", .overVideo) { [weak self] _ in self?.skip(-10) }, toggleButton!, ActionButton("+10 s", .overVideo) { [weak self] _ in self?.skip(10) }] {
            item.contentEdgeInsets = UIEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
            middle.addArrangedSubview(item)
        }

        nextButton = ActionButton("Next", .overVideo) { [weak self] _ in self?.playNext(finished: false) }
        creditsButton = ActionButton("Next episode", .filled) { [weak self] _ in self?.playNext(finished: true) }
        creditsButton.isHidden = true
        slider.addTarget(self, action: #selector(dragged), for: .valueChanged)
        slider.addTarget(self, action: #selector(dropped), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        for label in [passed, left] {
            label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let row = UIStackView(.horizontal, 14, [passed, slider, left, nextButton], align: .center)
        bottom.add(row)
        message.textAlignment = .center
        for item in [top, bottom, middle, message, spinner, creditsButton!] { view.add(item) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: safe.topAnchor), top.leadingAnchor.constraint(equalTo: safe.leadingAnchor), top.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            bottom.leadingAnchor.constraint(equalTo: safe.leadingAnchor), bottom.trailingAnchor.constraint(equalTo: safe.trailingAnchor), bottom.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: bottom.leadingAnchor, constant: 20), row.trailingAnchor.constraint(equalTo: bottom.trailingAnchor, constant: -20),
            row.topAnchor.constraint(equalTo: bottom.topAnchor, constant: 12), row.bottomAnchor.constraint(equalTo: bottom.bottomAnchor, constant: -12), row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            middle.centerXAnchor.constraint(equalTo: view.centerXAnchor), middle.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor), spinner.bottomAnchor.constraint(equalTo: middle.topAnchor, constant: -24),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor), message.topAnchor.constraint(equalTo: middle.bottomAnchor, constant: 24), message.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.7),
            creditsButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20), creditsButton.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -16),
        ])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Something can be shown above the player for a moment.
        guard isBeingDismissed || presentingViewController == nil else { return }
        shut()
    }

    private func shut() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        number += 1
        tokens.forEach(NotificationCenter.default.removeObserver)
        retire()
        media = nil
        UIApplication.shared.isIdleTimerDisabled = false
        TV.shared.sendPositions()
        EventLog.shared.add("Player: closed")
    }

    /// Stops the player in the background and puts a new one in its place.
    private func retire() {
        guard player.media != nil else { return }
        let (old, view, begun) = (player, stage, Date())
        (player, stage) = (VLCMediaPlayer(), UIView())
        view.isHidden = true
        Self.closer.async {
            old.stop()
            let took = Date().timeIntervalSince(begun)
            // The view outlives everything that draws in it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { view.removeFromSuperview() }
            EventLog.shared.add("Player: engine stopped in \(seconds(took))")
        }
    }

    // MARK: Opening

    private func begin() {
        name.text = Titles.shared.name(of: video)
        viewing = Viewing(isWatched: Model.shared.positions[video.id]?.watched == true)
        resumeAt = wantedStart ?? Titles.shared.start(of: video)
        (subtitleFile, retries, creditsButton.isHidden) = (nil, 0, true)
        nextButton.isHidden = Titles.shared.following(video, limit: 1).isEmpty
        open(renew: false, isAllowed: false)
    }

    /// `isAllowed` means that the person wants to play it here in spite of the warning.
    private func open(renew: Bool, isAllowed: Bool) {
        number += 1
        let (number, video) = (number, video)
        (phase, startTook, hasChosenTracks, target, opened, lastPlace, lastMoved) = (.opening, nil, false, nil, Date(), -1, Date())
        message.text = nil
        showBars(true)
        spinner.startAnimating()
        retire()
        media = nil
        log.reset()
        Work.attempt({ try Player.prepare(video, renew: renew) }) { [weak self] result in
            guard let self, number == self.number else { return }
            switch result {
            case .failure(let error): self.fail(error.localizedDescription, (error as? TorBoxError)?.code ?? "link")
            case .success(let prepared):
                self.prepared = prepared
                if !isAllowed, let problem = prepared.problem { self.warn(problem) } else { self.load(prepared) }
            }
        }
    }

    private func warn(_ problem: String) {
        spinner.stopAnimating()
        EventLog.shared.add("Player: warned about \(problem)")
        let hasTV = TV.shared.paired != nil
        let alert = UIAlertController(
            title: "This video probably won't play well here", message: "It is \(problem), which is too much for this iPad." + (hasTV ? "" : " Add your TV in Settings to play it there."), preferredStyle: .alert
        )
        if hasTV {
            alert.addAction(UIAlertAction(title: "Play on \(TV.shared.name)", style: .default) { _ in
                guard let page = self.presentingViewController else { return }
                let (video, place) = (self.video, self.resumeAt)
                page.dismiss(animated: true) { Player.playOnTV(video, from: place, on: page) }
            })
        }
        alert.addAction(UIAlertAction(title: "Play here anyway", style: .default) { _ in
            guard let prepared = self.prepared else { return }
            self.spinner.startAnimating()
            self.load(prepared)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in self.close() })
        show(alert)
    }

    private func load(_ prepared: Player.Prepared) {
        guard let url = URL(string: prepared.link) else { return fail("This link cannot be opened.", "link") }
        AirTVSetUsesAppleHEVC(true)
        AirTVSetTransfer(Int32(prepared.transfer))
        let media: VLCMedia? = VLCMedia(url: url)
        media?.addOption(":network-caching=3000")
        // Lets Apple's decoder work without the chip, and asks it for 8-bit pictures, which this iPad's graphics chip can show.
        media?.addOption(":no-videotoolbox-hw-decoder-only")
        media?.addOption(":videotoolbox-cvpx-chroma=420v")
        if resumeAt > 0 { media?.addOption(":start-time=\(Int(resumeAt))") }
        if let contents = prepared.contents, !contents.audio.isEmpty {
            media?.addOption(":audio-track=\(Matroska.Stream.sound(in: contents.audio, folder: video.folder))")
            if let subtitles = Matroska.Stream.subtitles(in: contents.subtitles, folder: video.folder) { media?.addOption(":sub-track=\(subtitles)") }
        }
        (self.media, opened, lastMoved) = (media, Date(), Date())
        picture.fill(with: stage)
        player.drawable = stage
        player.media = media
        player.play()
        isWanted = true
        EventLog.shared.add("Player: opening")
    }

    private func fail(_ text: String, _ code: String) {
        phase = .failed
        spinner.stopAnimating()
        message.text = text
        showBars(true)
        EventLog.shared.add("Player: failed, \(code), \(log.notes)")
    }

    /// The connection was lost, or the link no longer works. It is opened again at the same place, with a new link.
    private func recover(_ reason: String) {
        if phase == .playing, position > 0 { resumeAt = position }
        guard retries < 2 else { return fail("This video could not be played.", reason) }
        retries += 1
        EventLog.shared.add("Player: opening again, \(reason)")
        open(renew: true, isAllowed: true)
    }

    // MARK: Where it is

    private var position: Double { Double(player.time.intValue) / 1000 }
    private var duration: Double {
        let length = Double(media?.length.intValue ?? 0) / 1000
        return length > 0 ? length : prepared?.contents?.duration ?? 0
    }

    private func tick() {
        guard phase == .opening || phase == .playing, media != nil, number > 0 else { return }
        let place = position
        if place != lastPlace {
            (lastPlace, lastMoved) = (place, Date())
            if let target, abs(place - target.place) < 6 || Date().timeIntervalSince(target.time) > 8 { self.target = nil }
        }
        // VLC puts an object of its own in `player.media` once it plays, so that cannot be compared with `media`.
        if phase == .opening, place > 0, player.isPlaying {
            phase = .playing
            startTook = Date().timeIntervalSince(opened)
            EventLog.shared.add("Player: started")
            savedAt = Date()
            barsSince = Date()
        }
        switch player.state {
        case .error: return recover("error")
        case .ended:
            // It also says this when the connection was cut.
            if duration > 0, phase == .playing, lastPlace < duration - 30, lastPlace / duration < Positions.watchedShare { return recover("cut off") }
            if phase == .playing { return end() }
            // Just after the last video, this can still be about that one.
            if Date().timeIntervalSince(opened) > 3 { return recover("ended while opening") }
        default: break
        }
        if phase == .playing {
            if !hasChosenTracks { chooseTracks() }
            viewing.moved(to: place, duration: duration)
            if Date().timeIntervalSince(savedAt) > 10 { save() }
            creditsButton.isHidden = nextButton.isHidden || duration < 300 || place / duration < 0.96
        }
        let isStuck = isWanted && Date().timeIntervalSince(lastMoved) > 1
        if isStuck { spinner.startAnimating() } else { spinner.stopAnimating() }
        if phase == .opening, player.media != nil, Date().timeIntervalSince(opened) > 45 { return recover("no start") }
        if phase == .playing, isWanted, !isDragging, presentedViewController == nil, !top.isHidden, Date().timeIntervalSince(barsSince) > 5 { showBars(false) }
        updateTimes()
    }

    private func updateTimes() {
        guard !isDragging, !top.isHidden else { return }
        let place = target?.place ?? (phase == .playing ? position : resumeAt)
        slider.value = duration > 0 ? Float(place / duration) : 0
        (passed.text, left.text) = (clock(place), duration > 0 ? "−" + clock(duration - place) : "")
        toggleButton.setTitle(isWanted ? "Pause" : "Play", for: .normal)
    }

    private func save() {
        savedAt = Date()
        guard phase == .playing, duration > 0, position > 0, !viewing.keepsRecord(at: position, duration: duration) else { return }
        Model.shared.save(video, position: position, duration: duration, watched: viewing.isWatched)
    }

    private func end() {
        phase = .ended
        logResult()
        let length = duration
        if length > 0 { Model.shared.save(video, position: length, duration: length, watched: true) }
        // Episodes follow each other. After a movie there is nothing more to see.
        guard Titles.shared.catalogue.entry(for: video.id)?.season != nil, let next = Titles.shared.following(video, limit: 1).first else { return dismiss(animated: true) }
        start(next)
    }

    /// `finished` means that only the credits are left.
    private func playNext(finished: Bool) {
        guard let next = Titles.shared.following(video, limit: 1).first else { return }
        if finished, phase == .playing, duration > 0 {
            viewing.finish()
            Model.shared.save(video, position: position, duration: duration, watched: true)
        } else { save() }
        logResult()
        start(next)
    }

    private func start(_ next: Video) {
        (video, wantedStart) = (next, nil)
        begin()
        TV.shared.sendPositions()
    }

    private func logResult() {
        guard let startTook, let numbers = media?.statistics else { return }
        let transfer = prepared?.transfer ?? 0
        let colours = transfer == AirTVTransferPQ ? "HDR10" : transfer == AirTVTransferHLG ? "HLG" : "ordinary"
        EventLog.shared.add(
            "Player: started after \(seconds(startTook)), \(prepared?.contents?.video.map { "\($0.codec) \($0.width)x\($0.height)" } ?? "not MKV"), decoder \(log.decoder), colors \(colours)"
                + (transfer == 0 ? "" : AirTVConversions() > 0 ? " converted" : " NOT converted")
                + ", shown \(numbers.displayedPictures), lost \(numbers.lostPictures), sound lost \(numbers.lostAudioBuffers), \(log.notes), memory \(Device.memory) MB"
        )
    }

    // MARK: Tracks

    private struct Track {
        var id: Int32
        var stream: Matroska.Stream
    }

    private static let codecs = [
        "mp4a": "aac", "a52 ": "ac3", "eac3": "eac3", "dts ": "dts", "trhd": "truehd", "mlp ": "mlp", "flac": "flac", "Opus": "opus", "mpga": "mp3", "vorb": "vorbis",
        "subt": "subrip", "ssa ": "ass", "tx3g": "mov_text", "wvtt": "webvtt", "bdpg": "hdmv_pgs_subtitle", "spu ": "dvd_subtitle", "dvbs": "dvb_subtitle",
    ]

    /// The tracks inside the video, as VLC numbers them, with the file's own names for them when it says so.
    private func tracks(_ kind: String, _ known: [Matroska.Stream]?) -> [Track] {
        let all = (media?.tracksInformation as? [[String: Any]] ?? []).filter { $0[VLCMediaTracksInformationType] as? String == kind }
        return all.enumerated().compactMap { place, track in
            guard let id = (track[VLCMediaTracksInformationId] as? NSNumber)?.int32Value else { return nil }
            if let known, known.count == all.count { return Track(id: id, stream: known[place]) }
            let code = UInt32(truncatingIfNeeded: (track[VLCMediaTracksInformationCodec] as? NSNumber)?.intValue ?? 0)
            let name = String(decoding: (0..<4).map { UInt8((code >> ($0 * 8)) & 0xFF) }, as: UTF8.self)
            return Track(id: id, stream: .init(
                codec: Self.codecs[name] ?? name.trimmingCharacters(in: .whitespaces).lowercased(), language: track[VLCMediaTracksInformationLanguage] as? String ?? "",
                name: track[VLCMediaTracksInformationDescription] as? String ?? ""
            ))
        }
    }

    private var sounds: [Track] { tracks(VLCMediaTracksInformationTypeAudio, prepared?.contents?.audio) }
    private var texts: [Track] { tracks(VLCMediaTracksInformationTypeText, prepared?.contents?.subtitles) }

    private func chooseTracks() {
        let (sounds, texts) = (sounds, texts)
        guard !sounds.isEmpty || Date().timeIntervalSince(opened) > (startTook ?? 0) + 3 else { return }
        hasChosenTracks = true
        if !sounds.isEmpty {
            let wanted = sounds[Matroska.Stream.sound(in: sounds.map(\.stream), folder: video.folder)].id
            if player.currentAudioTrackIndex != wanted { player.currentAudioTrackIndex = wanted }
        }
        let chosen = Matroska.Stream.subtitles(in: texts.map(\.stream), folder: video.folder)
        let wanted = chosen.map { texts[$0].id } ?? -1
        if player.currentVideoSubTitleIndex != wanted { player.currentVideoSubTitleIndex = wanted }
        // A separate file is used when the video has none that fit.
        if chosen == nil, Matroska.Stream.wantsSubtitles(video.folder), let file = Model.shared.library.subtitles(for: video).first { use(file) }
    }

    private func chooseSound(_ source: UIView) {
        let now = player.currentAudioTrackIndex
        let all = sounds.enumerated().map { place, track in
            Choice(title: track.stream.menuName(place + 1), isChosen: track.id == now) {
                self.player.currentAudioTrackIndex = track.id
                Model.shared.remember(in: self.video.folder) { $0.audio = track.stream.memory }
            }
        }
        choose(all.isEmpty ? "This video has no other sound" : "Sound", from: source, all)
    }

    private func chooseSubtitles(_ source: UIView) {
        let now = player.currentVideoSubTitleIndex
        var all = [Choice(title: "Off", isChosen: now < 0) {
            self.subtitleFile = nil
            self.player.currentVideoSubTitleIndex = -1
            Model.shared.remember(in: self.video.folder) { $0.subtitles = .off }
        }]
        all += texts.enumerated().map { place, track in
            Choice(title: track.stream.menuName(place + 1), isChosen: track.id == now && subtitleFile == nil) {
                self.subtitleFile = nil
                self.player.currentVideoSubTitleIndex = track.id
                Model.shared.remember(in: self.video.folder) { $0.subtitles = .track(track.stream.memory) }
            }
        }
        all += Model.shared.library.subtitles(for: video).map { file in Choice(title: file.name, isChosen: file == subtitleFile) { self.use(file) } }
        choose("Subtitles", from: source, all)
    }

    /// VLC reads the file from this device, because the link does not say what it is.
    private func use(_ file: Library.Subtitle) {
        subtitleFile = file
        let number = number
        Work.attempt({ () -> URL in
            let link = try Model.shared.link(to: file.id)
            guard let url = URL(string: link) else { throw TorBoxError.notResponding }
            let (data, _) = try URLSession.shared.answer(to: URLRequest(url: url))
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("subtitles-\(file.id.download)-\(file.id.file).srt")
            try data.write(to: place)
            return place
        }) { [weak self] result in
            guard let self, number == self.number, self.subtitleFile == file else { return }
            switch result {
            case .success(let place): _ = self.player.addPlaybackSlave(place, type: .subtitle, enforce: true)
            case .failure:
                self.subtitleFile = nil
                self.tell("These subtitles could not be loaded.")
            }
        }
    }

    // MARK: Controls

    private func showBars(_ isShown: Bool) {
        barsSince = Date()
        for bar in [top, bottom, middle] { bar.isHidden = !isShown }
        updateTimes()
    }

    @objc private func tapped() { showBars(top.isHidden) }

    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        let share = tap.location(in: view).x / max(1, view.bounds.width)
        if share < 0.35 { skip(-10) } else if share > 0.65 { skip(10) } else { toggle() }
    }

    private func toggle() {
        barsSince = Date()
        guard phase != .failed else { return begin() }
        guard phase == .playing else { return }
        if isWanted { pause() } else {
            isWanted = true
            lastMoved = Date()
            player.play()
        }
        updateTimes()
    }

    private func pause() {
        guard phase == .playing, isWanted else { return }
        isWanted = false
        player.pause()
        save()
        updateTimes()
    }

    private func skip(_ step: Double) { seek(to: (target?.place ?? position) + step) }

    private func seek(to place: Double) {
        guard phase == .playing else { return }
        let place = min(max(0, place), max(0, duration > 0 ? duration - 2 : place))
        (target, lastMoved, barsSince) = ((place, Date()), Date(), Date())
        player.time = VLCTime(int: Int32(place * 1000))
        updateTimes()
    }

    @objc private func dragged() {
        isDragging = true
        barsSince = Date()
        let place = Double(slider.value) * duration
        (passed.text, left.text) = (clock(place), "−" + clock(duration - place))
    }

    @objc private func dropped() {
        isDragging = false
        seek(to: Double(slider.value) * duration)
    }

    private func close() {
        EventLog.shared.add("Player: closing, \(phase)")
        save()
        logResult()
        dismiss(animated: true)
    }

    /// It plays on here until the TV has started.
    private func moveToTV() {
        guard phase == .playing else { return }
        let (sounds, texts) = (sounds, texts)
        let sound = sounds.firstIndex { $0.id == player.currentAudioTrackIndex } ?? 0
        let chosen = subtitleFile == nil ? texts.firstIndex { $0.id == player.currentVideoSubTitleIndex } : nil
        let video = video
        var result = Player.request(
            video, picture: prepared?.contents?.video?.name ?? "", audio: sounds.map(\.stream), sound: sound, subtitles: texts.map(\.stream), chosen: chosen, duration: duration,
            place: { [weak self] in self.map { $0.target?.place ?? $0.position } }, isMoving: { [weak self] in self?.player.isPlaying ?? false }
        )
        // What is shown now counts, also when the settings say something else.
        if case .success(var request) = result, chosen == nil {
            request.subtitle = subtitleFile.map { "srt:\($0.id)" } ?? "off"
            result = .success(request)
        }
        HandoverPage.start(on: self, video, make: { $0(result) }) { [weak self] in
            guard let self, let page = self.presentingViewController else { return }
            self.pause()
            self.logResult()
            page.dismiss(animated: true) { page.show(RemotePage()) }
        }
    }
}

/// Listens for which decoder VLC chose and what went wrong. Only known phrases are kept, because the messages can hold links.
final class DecoderLog: NSObject, VLCLogging {
    static let shared = DecoderLog()
    private static var isStarted = false

    /// It listens from the first video on. Taking it away again would wait for VLC.
    static func start() {
        guard !isStarted else { return }
        isStarted = true
        VLCLibrary.shared().loggers = [shared]
    }

    func reset() {
        lock.lock()
        (name, seen) = ("", [:])
        lock.unlock()
    }

    var level = VLCLogLevel(rawValue: 3)!

    private static let phrases = [
        "picture is too late", "late frames, dropping", "5 seconds of late video", "Failed to adapt decoder format to display",
        "failed to create video output", "Failed to create video converter", "Failed to convert", "Too high level of recursion", "device doesn't support HEVC",
        "vt decoder failure", "video format description creation failed",
    ]

    /// VLC writes from its own threads.
    private let lock = NSLock()
    private var name = ""
    private var seen: [String: Int] = [:]

    var decoder: String {
        lock.lock()
        defer { lock.unlock() }
        return name.isEmpty ? "unknown" : name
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
        if let phrase { seen[phrase, default: 0] += 1 }
        lock.unlock()
    }
}
