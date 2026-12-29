import Foundation

/// Writes in the problem report why AirTV closed by itself. iPadOS records that too, but the main app's lines about it can come hours later.
enum CrashNote {
    static func start() {
        NSSetUncaughtExceptionHandler { problem in
            CrashNote.write("\(problem.name.rawValue), \(problem.reason ?? "no reason")", problem.callStackSymbols)
        }
        for kind in [SIGTRAP, SIGILL] {
            signal(kind) { number in
                signal(number, SIG_DFL)
                CrashNote.write("stopped by its own check, signal \(number)", Thread.callStackSymbols)
                raise(number)
            }
        }
    }

    private static func write(_ reason: String, _ stack: [String]) {
        // A line is "3   AirTV   0x000000010 name + 12". The number and the address say nothing.
        let places = stack.prefix(24).map { line in
            line.split(separator: " ", omittingEmptySubsequences: true).enumerated().filter { $0.offset != 0 && $0.offset != 2 }.map { String($0.element) }.joined(separator: " ")
        }
        // Reasons are Apple's own sentences. One with a link or a path in it is left out, and a long one is cut off.
        let reason = reason.contains("/") ? "reason left out" : String(reason.prefix(300))
        LogFile.shared.write(LogFile.line("AirTV closed by itself: \(reason). At: \(places.joined(separator: " | "))"))
        // The line is written on another thread.
        Thread.sleep(forTimeInterval: 0.4)
    }
}
