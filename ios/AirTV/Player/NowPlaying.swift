import MediaPlayer
import UIKit

/// Shows the video in Control Centre and on the lock screen, and carries out the buttons pressed there.
@MainActor
final class NowPlaying {
    struct Actions {
        var play: () -> Void
        var pause: () -> Void
        var skip: (Double) -> Void
        var seek: (Double) -> Void
    }

    private struct Shown: Equatable {
        var caption: Caption
        var place: String
        var duration: Double
        var isPlaying: Bool
        var picture: URL?
    }

    /// What has been fetched for the video on show.
    private struct Extras {
        var episodes: [EpisodeDetails] = []
        var picture: (url: URL, artwork: MPMediaItemArtwork)?
    }

    private var shown: Shown?
    private var shownPosition = 0.0
    private var shownAt = Date.now
    private var targets: [(command: MPRemoteCommand, target: Any)] = []
    private var extras = Extras()
    private var fetched: (video: FileID, title: TitleID?)?
    private var fetching: Task<Void, Never>?

    private static let skip = 10.0

    func start(_ actions: Actions) {
        stop()
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { _ in actions.play() }
        add(center.pauseCommand) { _ in actions.pause() }
        add(center.togglePlayPauseCommand) { [weak self] _ in
            if self?.shown?.isPlaying == true { actions.pause() } else { actions.play() }
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skip)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skip)]
        add(center.skipBackwardCommand) { _ in actions.skip(-Self.skip) }
        add(center.skipForwardCommand) { _ in actions.skip(Self.skip) }
        add(center.changePlaybackPositionCommand) { event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { actions.seek(event.positionTime) }
        }
    }

    /// Call this often. The system counts the time itself, so it is told only about changes.
    /// `place` says where the video plays, when that is not this device.
    func update(_ video: Video, place: String = "", position: Double, duration: Double, isPlaying: Bool) {
        fetchExtras(video)
        let caption = TitleStore.shared.catalogue.caption(for: video, episodes: extras.episodes)
        let now = Shown(caption: caption, place: place, duration: duration, isPlaying: isPlaying, picture: extras.picture?.url)
        show(now, position)
    }

    /// For a video that is not in this device's library.
    func update(title: String, place: String, position: Double, duration: Double, isPlaying: Bool) {
        show(Shown(caption: Caption(title: title, detail: ""), place: place, duration: duration, isPlaying: isPlaying), position)
    }

    private func show(_ now: Shown, _ position: Double) {
        let expected = shownPosition + (shown?.isPlaying == true ? Date.now.timeIntervalSince(shownAt) : 0)
        guard now != shown || abs(position - expected) > 1 else { return }
        (shown, shownPosition, shownAt) = (now, position, .now)
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: now.caption.title,
            MPMediaItemPropertyArtist: [now.caption.detail, now.place].filter { !$0.isEmpty }.joined(separator: " · "),
            MPMediaItemPropertyPlaybackDuration: now.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: now.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        // Only a live stream is shown without a length.
        if now.duration <= 0 { info[MPNowPlayingInfoPropertyIsLiveStream] = true }
        if now.picture != nil, let picture = extras.picture { info[MPMediaItemPropertyArtwork] = picture.artwork }
        center.nowPlayingInfo = info
        center.playbackState = now.isPlaying ? .playing : .paused
    }

    /// Fetches the episode's name and the poster, once for each video. The library can find its title later, and then it runs again.
    private func fetchExtras(_ video: Video) {
        let store = TitleStore.shared
        let title = store.card(of: video)?.summary
        guard fetched?.video != video.id || fetched?.title != title?.id else { return }
        fetched = (video.id, title?.id)
        fetching?.cancel()
        extras = Extras()
        guard let title else { return }
        let season = store.catalogue.entry(for: video.id)?.season
        fetching = Task { [weak self] in
            if title.id.kind == .show, let season {
                let episodes = await store.episodes(title.id, season: season)
                if Task.isCancelled { return }
                self?.extras.episodes = episodes
            }
            guard let url = title.poster.flatMap({ MovieDatabase.picture($0, .poster) }), let image = await Pictures.load(url),
                  !Task.isCancelled else { return }
            self?.extras.picture = (url, Self.artwork(image))
        }
    }

    /// The system asks for the picture on a thread of its own, so this must not belong to the main one.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    func stop() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        shown = nil
        fetching?.cancel()
        (fetched, extras) = (nil, Extras())
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { event in
            // The system normally calls this on the main thread. Nothing promises that, and assuming it elsewhere would end the app.
            if Thread.isMainThread {
                MainActor.assumeIsolated { action(event) }
            } else {
                DispatchQueue.main.async { action(event) }
            }
            return .success
        }
        targets.append((command, target))
    }
}
