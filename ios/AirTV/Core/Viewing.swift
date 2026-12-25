import Foundation

/// Decides whether a video counts as watched while it plays. The TV has the same rules in positions.ts.
///
/// It counts from 90% on. Playing part of a watched video again changes nothing for the first minute. After that it is a video
/// that was started, and goes back to Continue Watching at the place it has reached.
struct Viewing: Equatable, Sendable {
    private(set) var isWatched: Bool
    private var replayed = 0.0
    private var last: Double?

    private static let replayLimit = 60.0
    /// A larger step is a skip.
    private static let longestStep = 5.0

    init(isWatched: Bool) { self.isWatched = isWatched }

    mutating func moved(to position: Double, duration: Double) {
        let step = last.map { position - $0 } ?? 0
        last = position
        guard duration > 0 else { return }
        if position / duration >= Positions.watchedShare {
            (isWatched, replayed) = (true, 0)
        } else if isWatched, step > 0, step <= Self.longestStep {
            replayed += step
            if replayed > Self.replayLimit { (isWatched, replayed) = (false, 0) }
        }
    }

    /// The credits were left for the next video.
    mutating func finish() { (isWatched, replayed) = (true, 0) }

    /// While a watched video is only looked at again, its record stays as it is.
    func keepsRecord(at position: Double, duration: Double) -> Bool {
        isWatched && duration > 0 && position / duration < Positions.watchedShare
    }
}
