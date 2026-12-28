import Foundation

/// Runs the app's test of Apple's decoder on an MKV file, and fails if any picture does.
@main
enum SpeedCheck {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        guard let track = Matroska.track(in: data) else { exit(1) }
        let lock = NSLock()
        var shown = 0
        let speed = DecoderSpeed()
        speed.show = { _ in
            lock.lock()
            shown += 1
            lock.unlock()
        }
        let words = speed.run(data, track)
        print("\(words), shown \(shown)")
        exit(words.contains("failed 0,") && shown > 5 ? 0 : 1)
    }
}
