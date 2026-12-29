import AVFoundation
import UIKit

/// The small window stayed empty on the first iPad Pro. This starts its picture again once the window is there, and notes in the problem report what
/// iPadOS says about the picture before and after that.
@MainActor
enum SmallWindow {
    static func opened(_ layer: AVSampleBufferDisplayLayer) {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            note("open", layer)
            // Empties what waits, so that the next picture is a new start for the window too.
            layer.flush()
            PlayerModel.shared.refresh()
            try? await Task.sleep(for: .seconds(2))
            note("after a new start", layer)
        }
    }

    private static func note(_ moment: String, _ layer: AVSampleBufferDisplayLayer) {
        let status = switch layer.status {
        case .rendering: "drawing"
        case .failed: "failed"
        default: "unknown"
        }
        let error = (layer.error as NSError?).map { "\($0.domain) \($0.code)" } ?? "none"
        let size = "\(Int(layer.bounds.width)) by \(Int(layer.bounds.height))"
        let clock = layer.controlTimebase.map { "\(CMTimebaseGetRate($0))" } ?? "none"
        EventLog.shared.add(
            "Small window: \(moment), picture \(status), error \(error), takes more \(layer.isReadyForMoreMediaData), "
                + "must be emptied \(layer.requiresFlushToResumeDecoding), \(size), hidden \(layer.isHidden), clock \(clock)"
        )
    }
}
