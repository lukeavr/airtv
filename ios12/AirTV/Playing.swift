import UIKit

extension Matroska.Track {
    /// Why this iPad can't play it well, if the file says so.
    var problem: String? {
        if isH264, depth == 10 { return "10-bit H.264" }
        if isHEVC, dolbyProfile == 5 { return "Dolby Vision without an ordinary picture" }
        return width > 2000 && isHEVC ? "4K HEVC" : nil
    }

    /// The codec under the name that the TV uses.
    var name: String { isHEVC ? "hevc" : isH264 ? "h264" : "" }
}

extension Matroska.Stream {
    private static let formats = [
        "aac": "AAC", "ac3": "AC-3", "eac3": "E-AC-3", "dts": "DTS", "truehd": "TrueHD", "flac": "FLAC", "opus": "Opus", "mp3": "MP3",
        "subrip": "SRT", "ass": "ASS", "mov_text": "Text", "webvtt": "WebVTT", "hdmv_pgs_subtitle": "PGS", "dvd_subtitle": "DVD",
    ]

    var memory: TrackMemory { TrackMemory(language: language, name: name) }
    var isImage: Bool { HandoffPlan.imageSubtitles.contains(codec) }
    var format: String { Self.formats[codec] ?? codec.uppercased() }
    var forTV: Message.Track { Message.Track(language: language, name: name, format: format) }

    /// Such as "English, Commentary, AC-3".
    func menuName(_ number: Int) -> String {
        let language = TrackChoice.name(of: language)
        guard language != nil || !name.isEmpty else { return "Track \(number), \(format)" }
        return [language, name.isEmpty ? nil : name, format].compactMap { $0 }.joined(separator: ", ")
    }

    private var isForced: Bool { name.lowercased().contains("forced") }

    /// Which sound plays: the one chosen before in the folder, or the first in the chosen language.
    static func sound(in all: [Matroska.Stream], folder: String) -> Int {
        let wanted = Model.shared.tracks[folder]?.audio ?? TrackMemory(language: Options.audioLanguage, name: "")
        return TrackChoice.match(wanted, in: all.map(\.memory)) ?? 0
    }

    /// Which subtitles show, or nil for none.
    static func subtitles(in all: [Matroska.Stream], folder: String) -> Int? {
        switch Model.shared.tracks[folder]?.subtitles {
        case .off?: return nil
        case .track(let wanted)?: return TrackChoice.match(wanted, in: all.map(\.memory))
        case nil:
            guard !Options.subtitleLanguage.isEmpty else { return nil }
            // Forced ones only translate signs, so whole ones come first.
            let same = all.indices.filter { TrackChoice.same(all[$0].language, Options.subtitleLanguage) }
            return same.first { !all[$0].isForced } ?? same.first
        }
    }

    static func wantsSubtitles(_ folder: String) -> Bool {
        switch Model.shared.tracks[folder]?.subtitles {
        case .off?: return false
        case .track?: return true
        case nil: return !Options.subtitleLanguage.isEmpty
        }
    }
}

/// Starting a video, here or on the TV.
enum Player {
    /// What has to be known before a video opens.
    struct Prepared {
        var link: String
        /// Nil for another kind of file than MKV, which does not tell in its first part.
        var contents: Matroska.Contents?
        /// The file's own numbers for brightness: 16 is HDR10, 18 is HLG and 0 is ordinary.
        var transfer: Int
        /// Why this iPad cannot play it well.
        var problem: String?
    }

    /// Waits for TorBox, so it runs in the background.
    static func prepare(_ video: Video, renew: Bool = false) throws -> Prepared {
        let link = try Model.shared.link(to: video.id, renew: renew)
        guard let url = URL(string: link) else { throw TorBoxError.notResponding }
        // An addon does not always say what kind of file it has.
        let isMKV = video.id.kind == .link || ["mkv", "webm"].contains((video.fileName as NSString).pathExtension.lowercased())
        let contents = isMKV ? Fetch.wait(for: url, count: 1_000_000).flatMap(Matroska.contents) : nil
        if let track = contents?.video { return Prepared(link: link, contents: contents, transfer: track.transfer ?? 0, problem: track.problem) }
        // For other files, the name is all there is to go by.
        let quality = Title.quality(of: "\(video.fileName) \(video.path.first ?? "")")
        let isH264 = ["x264", "h264", "h.264", "avc"].contains { video.fileName.lowercased().contains($0) }
        return Prepared(link: link, contents: contents, transfer: quality.contains("HDR") ? 16 : 0, problem: quality.contains("4K") && !isH264 ? "4K HEVC" : nil)
    }

    /// `place` is where it starts. Without one, it carries on where it was left.
    static func play(_ video: Video, from place: Double? = nil, on page: UIViewController) {
        opened(video, on: page) { page.show(PlayerPage($0, from: place)) }
    }

    /// An addon's video that was watched on another device has no link here, so its streams are asked for first.
    private static func opened(_ video: Video, on page: UIViewController, then use: @escaping (Video) -> Void) {
        guard !Model.shared.canOpen(video), let title = video.id.linkedTitle else { return use(video) }
        page.findStreams(title, video.folderName, video.id.linkedPlace?.season, video.id.linkedPlace?.episode, prefer: Model.shared.provider(for: title), use: use)
    }

    static func playOnTV(_ video: Video, from place: Double? = nil, on page: UIViewController) {
        guard TV.shared.paired != nil else { return page.tell("No TV yet", "Add your TV in Settings first.") }
        opened(video, on: page) { send($0, from: place, on: page) }
    }

    private static func send(_ video: Video, from place: Double?, on page: UIViewController) {
        HandoverPage.start(on: page, video) { done in
            Work.attempt({ try prepare(video) }) { result in
                done(result.flatMap { prepared in
                    let contents = prepared.contents ?? Matroska.Contents()
                    return request(
                        video, picture: contents.video?.name ?? "", audio: contents.audio, sound: Matroska.Stream.sound(in: contents.audio, folder: video.folder),
                        subtitles: contents.subtitles, chosen: Matroska.Stream.subtitles(in: contents.subtitles, folder: video.folder),
                        duration: contents.duration > 0 ? contents.duration : Model.shared.positions[video.id]?.duration ?? 0, place: { place ?? Titles.shared.start(of: video) }, isMoving: { false }
                    )
                })
            }
        }
    }

    /// Decides how the video goes to the TV, by the main app's own rules.
    static func request(
        _ video: Video, picture: String, audio: [Matroska.Stream], sound: Int, subtitles: [Matroska.Stream], chosen: Int?, duration: Double,
        place: @escaping () -> Double?, isMoving: @escaping () -> Bool
    ) -> Result<TV.Request, Error> {
        func tracks(_ all: [Matroska.Stream], _ chosen: Int?) -> [HandoffPlan.Track] {
            all.enumerated().map { .init(codec: $1.codec, language: $1.language, name: $1.name, selected: $0 == chosen) }
        }
        let isAppleTV = TV.shared.paired?.isAppleTV == true
        let plan: HandoffPlan
        do {
            plan = isAppleTV ? HandoffPlan(audio: tracks(audio, sound), subtitles: tracks(subtitles, chosen))
                : try HandoffPlan(picture: picture, audio: tracks(audio, sound), subtitles: tracks(subtitles, chosen))
        } catch { return .failure(error) }
        var subtitle = plan.subtitle.map { "text:\($0)" } ?? (plan.findsSubtitles ? WebSubtitle.auto : "off")
        if subtitle == "off", chosen == nil, Matroska.Stream.wantsSubtitles(video.folder) {
            // The TV looks for English ones online by itself.
            if let file = Model.shared.library.subtitles(for: video).first { subtitle = "srt:\(file.id)" } else if TrackChoice.same(Options.subtitleLanguage, "en") { subtitle = WebSubtitle.auto }
        }
        return .success(TV.Request(
            video: video, place: place, isMoving: isMoving, duration: duration, audio: plan.audio, subtitle: subtitle,
            tracks: Message.Tracks(audio: audio.map(\.forTV), text: subtitles.filter { isAppleTV || !$0.isImage }.map(\.forTV))
        ))
    }

    /// What can be done with one video.
    static func choices(for video: Video, on page: UIViewController, marks: Bool = true) -> [UIViewController.Choice] {
        let place = Titles.shared.start(of: video)
        var all = [UIViewController.Choice(title: place > 0 ? "Resume here from \(clock(place))" : "Play here") { play(video, on: page) }]
        if TV.shared.paired != nil { all.append(.init(title: place > 0 ? "Resume on \(TV.shared.name)" : "Play on \(TV.shared.name)") { playOnTV(video, on: page) }) }
        if place > 0 { all.append(.init(title: "Play here from the start") { play(video, from: 0, on: page) }) }
        if Addons.shared.isReady, let item = Upcoming.item(for: video) {
            all.append(.init(title: "Choose another stream") { page.findStreams(item.title, Upcoming.name(of: item, video), item.place?.season, item.place?.episode) })
        }
        if marks {
            let isWatched = Model.shared.positions[video.id]?.watched == true
            all.append(.init(title: isWatched ? "Mark as unwatched" : "Mark as watched") { Model.shared.mark([video], watched: !isWatched) })
        }
        return all
    }
}

/// Fetches a part of a file. A server that would send the whole file instead is refused.
final class Fetch: NSObject, URLSessionDataDelegate {
    private var data = Data()
    private var status = 0
    private let done: (Data?) -> Void

    /// The same, waiting for it in the background.
    static func wait(for link: URL, from start: Int = 0, count: Int) -> Data? {
        let done = DispatchSemaphore(value: 0)
        var found: Data?
        part(of: link, from: start, count: count) {
            found = $0
            done.signal()
        }
        done.wait()
        return found
    }

    static func part(of link: URL, from start: Int = 0, count: Int, done: @escaping (Data?) -> Void) {
        var request = URLRequest(url: link)
        request.setValue("bytes=\(start)-\(start + count - 1)", forHTTPHeaderField: "Range")
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: settings, delegate: Fetch(done), delegateQueue: nil)
        session.dataTask(with: request).resume()
        session.finishTasksAndInvalidate()
    }

    private init(_ done: @escaping (Data?) -> Void) { self.done = done }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(status == 206 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { self.data.append(data) }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { done(status == 206 && error == nil ? data : nil) }
}

/// Shows how far a video has got on its way to the TV, and lets it be called off.
final class HandoverPage: UIViewController {
    private let label = UILabel(.headline, lines: 0)
    private let spinner = UIActivityIndicatorView(style: Theme.isDark ? .white : .gray)
    private var replace: ActionButton!
    private var listener: Listener?
    private var isCancelled = false

    /// `make` finds out what goes to the TV. `done` is called when the video plays there.
    static func start(on page: UIViewController, _ video: Video, make: @escaping (@escaping (Result<TV.Request, Error>) -> Void) -> Void, done: (() -> Void)? = nil) {
        let handover = HandoverPage()
        handover.modalPresentationStyle = .overFullScreen
        handover.modalTransitionStyle = .crossDissolve
        page.show(handover)
        func end(_ problem: String?) {
            handover.dismiss(animated: true) {
                if let problem { return page.tell(problem) }
                if let done { done() } else { page.show(RemotePage()) }
            }
        }
        // iOS cannot close a page that is still appearing, and the first answer can be there at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            make { result in
                guard !handover.isCancelled else { return end("") }
                switch result {
                case .failure(let error): end((error as? HandoffPlan.Refusal)?.text ?? error.localizedDescription)
                case .success(let request): TV.shared.handOff(request, done: end)
                }
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0, alpha: 0.5)
        let card = UIView()
        card.backgroundColor = Theme.solidCard
        card.round(14)
        label.textAlignment = .center
        replace = ActionButton("Play this instead", .filled) { _ in TV.shared.replaceOther() }
        let stack = UIStackView(.vertical, 18, [spinner, label, replace, ActionButton("Cancel") { [weak self] _ in
            self?.isCancelled = true
            TV.shared.cancelHandoff()
        }])
        card.fill(with: stack, inset: 24)
        view.add(card)
        NSLayoutConstraint.activate([card.centerXAnchor.constraint(equalTo: view.centerXAnchor), card.centerYAnchor.constraint(equalTo: view.centerYAnchor), card.widthAnchor.constraint(equalToConstant: 320)])
        spinner.startAnimating()
        listener = Listener([.tv]) { [weak self] in self?.update() }
        update()
    }

    private func update() {
        let step = TV.shared.step ?? .checking
        label.text = TV.shared.text(for: step)
        if case .asking = step { replace.isHidden = false } else { replace.isHidden = true }
    }
}
