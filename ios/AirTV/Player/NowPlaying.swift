import MediaPlayer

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
        var title: String
        var folder: String
        var duration: Double
        var isPlaying: Bool
    }

    private var shown: Shown?
    private var shownPosition = 0.0
    private var shownAt = Date.now
    private var targets: [(command: MPRemoteCommand, target: Any)] = []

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
    func update(title: String, folder: String, position: Double, duration: Double, isPlaying: Bool) {
        let now = Shown(title: title, folder: folder, duration: duration, isPlaying: isPlaying)
        let expected = shownPosition + (shown?.isPlaying == true ? Date.now.timeIntervalSince(shownAt) : 0)
        guard now != shown || abs(position - expected) > 1 else { return }
        (shown, shownPosition, shownAt) = (now, position, .now)
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyAlbumTitle: folder,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        center.playbackState = isPlaying ? .playing : .paused
    }

    func stop() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        shown = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { event in
            // The system calls this on the main thread.
            MainActor.assumeIsolated { action(event) }
            return .success
        }
        targets.append((command, target))
    }
}
