import Foundation

/// What plays on YouTube's own page on this device, for this person's other iPhones and iPads, and videos that come from them.
@MainActor
final class YouTubeHere {
    static let shared = YouTubeHere()

    private var place: YouTubePage.Place?
    private var quality: Message.Quality?
    private var read = Date.distantPast
    private var asked = Date.distantPast
    private var isAsking = false
    /// The video that has played on the page. One that was only opened, or was stopped from another device, does not count.
    private var played: String?
    private var playedAt = Date.distantPast
    private var isStopping = false
    private var work: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    /// Whether YouTube's page is the place on screen.
    private var isOnPage = false

    private static let askEvery = 1.0
    /// Without an answer for this long, iOS has frozen the page.
    private static let quietLimit = 6.0
    /// A video that has been paused for longer is no longer shown on the other devices.
    private static let pauseLimit: TimeInterval = 10 * 60
    private static let startLimit = 20.0
    /// A smaller difference between two devices is not worth a jump.
    private static let closeEnough = 2.0

    private init() {}

    /// YouTube's page, when it shows a video.
    var page: YouTubePage? {
        guard let web = SiteWeb.opened(.youTube), web.address.flatMap({ YouTubeVideo($0.absoluteString) }) != nil else { return nil }
        return YouTubePage(view: web.view)
    }

    /// Call this often. It asks the page about once a second.
    func look() {
        guard let page else {
            (place, played) = (nil, nil)
            return
        }
        let waited = Date.now.timeIntervalSince(asked)
        guard isAsking ? waited > Self.quietLimit : waited >= Self.askEvery else { return }
        (isAsking, asked) = (true, .now)
        Task {
            let new = await page.place()
            let answered = Date.now
            // Not every video has a choice.
            let found = new == nil ? nil : await page.qualities()
            quality = found.map { Message.Quality(names: $0.names, now: $0.now) }
            let wasSmall = place?.isInSmallWindow == true
            (isAsking, place, read) = (false, new, answered)
            // The small window went back to a page that is not on screen.
            if wasSmall, let new, !new.isInSmallWindow, new.isPlaying, !isOnPage { left() }
            guard let new, !isStopping else { return }
            if new.isPlaying {
                (played, playedAt) = (new.video, .now)
            } else if YouTubeOnTV.shared.video == new.video || Date.now.timeIntervalSince(playedAt) > Self.pauseLimit {
                // The TV has it now, or nobody is watching any more.
                played = nil
            }
        }
    }

    private var current: YouTubePage.Place? {
        guard let place, place.video == played, Date.now.timeIntervalSince(read) < Self.quietLimit else { return nil }
        return place
    }

    var isPlaying: Bool { current?.isPlaying == true }
    var video: YouTubeVideo? { current.map { YouTubeVideo(id: $0.video) } }

    /// What the other devices see. Nil when no video plays on the page.
    var shared: Message.State? {
        guard let place = current else { return nil }
        // During an advert only its own time is known.
        let isTimed = !place.isLive && !place.isAdvert
        let position = place.position + (place.isPlaying ? Date.now.timeIntervalSince(read) : 0)
        return Message.State(
            status: place.isAdvert ? "buffering" : place.isPlaying ? "playing" : "paused",
            file: YouTubeFile(id: place.video, isLive: place.isLive).file, title: place.title.isEmpty ? "YouTube" : place.title,
            folder: place.isAdvert ? "YouTube, advert" : "YouTube",
            position: isTimed ? min(position, max(place.duration, place.position)) : 0, duration: isTimed ? place.duration : 0,
            audio: 0, subtitle: "off", tracks: .init(), quality: quality
        )
    }

    // MARK: Going to another place in AirTV

    /// The video goes on where it is once the page is on screen again and Play is tapped.
    func arrived() {
        isOnPage = true
        leaving?.cancel()
    }

    /// Pauses the video, because its page is no longer on screen. One in the small window can still be seen, so that one plays on.
    /// Going to another app does not come here.
    func left() {
        isOnPage = false
        leaving?.cancel()
        guard let page else { return }
        leaving = Task {
            if await page.place()?.isInSmallWindow == true { return }
            guard !Task.isCancelled else { return }
            _ = await page.pause(canBeCancelled: true)
            asked = .distantPast
        }
    }

    // MARK: What the other devices ask

    func carryOut(_ action: String, number: Double?, text: String?) {
        guard let page, current != nil else { return }
        Task {
            switch action {
            case "play": await page.play()
            case "pause": _ = await page.pause()
            case "seek": if let number, number.isFinite { await page.seek(to: number) }
            case "live": await page.goLive()
            case "quality": if let text { await page.choose(quality: text) }
            default: return
            }
            // The other devices see the result soon.
            asked = .distantPast
        }
    }

    /// The video stops here, because another device or the TV carries on with it, or because one of them asked for it.
    func stop() {
        work?.cancel()
        played = nil
        guard let page else { return }
        isStopping = true
        Task {
            _ = await page.pause()
            await page.closeSmallWindow()
            isStopping = false
        }
    }

    // MARK: Videos from another device

    /// Opens the video on YouTube's page, which has to be on screen. Returns whether it plays. `position` is where the other device is now.
    func open(_ file: YouTubeFile, at position: @escaping () -> Double) async -> Bool {
        let page = YouTubePage(view: SiteWeb.of(.youTube).view)
        let youTube = YouTubeOnTV.shared
        youTube.isBringingBack = true
        defer { youTube.isBringingBack = false }
        isStopping = false
        page.load(YouTubeVideo(id: file.id, start: file.isLive ? 0 : Int(max(0, position()))))
        let begun = Date.now
        while Date.now.timeIntervalSince(begun) < Self.startLimit {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return false }
            guard let place = await page.place(), place.video == file.id, place.isPlaying else { continue }
            if !place.isLive, !place.isAdvert, abs(position() - place.position) > Self.closeEnough { await page.seek(to: position()) }
            log("opened a video after \(seconds(Date.now.timeIntervalSince(begun)))")
            return true
        }
        log("a video did not start")
        return false
    }

    /// Moves the video from another device to this one. It plays on there until it plays here.
    func take(_ file: YouTubeFile, from source: any PlaybackSource) {
        work?.cancel()
        YouTubeOnTV.shared.notice = nil
        work = Task {
            if await open(file, at: { source.livePosition }) {
                // Something else can have started there meanwhile.
                if source.youTube?.id == file.id { source.stop() }
            } else if !Task.isCancelled {
                YouTubeOnTV.shared.notice = "YouTube did not start here by itself. \(source.name) plays on."
            }
        }
    }

    /// Another device has started a video in YouTube's app on the TV in use. Without a link to that app, there is no remote for it here.
    func followTV() async {
        let youTube = YouTubeOnTV.shared
        guard let remote = youTube.useCurrentTV(), remote.isPaired else {
            youTube.notice = "The video plays in YouTube on \(TVModel.shared.name). This device is not linked with it."
            return
        }
        if !remote.isConnected { try? await remote.connect() }
        for _ in 0..<50 where !youTube.isPlaying { try? await Task.sleep(for: .milliseconds(100)) }
        if youTube.isPlaying { youTube.showsRemote = true }
    }

    private func log(_ text: String) { EventLog.shared.add("YouTube here: \(text)") }
}
