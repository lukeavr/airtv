import SwiftUI

/// Keeps where AirTV was when it closed unexpectedly. tvOS shows its own crash reports to nobody without a Mac, so the next visit shows this in
/// Settings. It holds places in the code and the events of the problem report, and nothing from the library.
@MainActor
enum CrashNote {
    /// What the last visit left, when it ended in a crash.
    private(set) static var last: String?

    private static let url = URL.airTV.appending(path: "crash.txt")

    /// Reads the last note, and gets ready for a new one. Call this before anything else.
    static func start() {
        try? FileManager.default.createDirectory(at: URL.airTV, withIntermediateDirectories: true)
        if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty { last = text }
        // The file is opened now, because little is allowed while the app is ending. It is emptied when the next crash is written.
        crashFile = open(url.path(percentEncoded: false), O_WRONLY | O_CREAT, 0o600)
        guard crashFile >= 0 else { return }
        // The first call loads a library, which must not happen inside the handler.
        _ = backtrace(crashFrames, crashFrameCount)
        NSSetUncaughtExceptionHandler { error in
            let places = error.callStackSymbols.prefix(24).joined(separator: "\n")
            writeCrash("\(error.name.rawValue): \(error.reason ?? "")\n\(places)\n")
            // The signal that follows has nothing to add.
            crashFile = -1
        }
        for number in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] { signal(number, crashSignal) }
    }

    /// The note for the Settings page, shortened to what fits on it: the kind of crash, then the innermost places.
    static var lines: [String] {
        (last ?? "").split(separator: "\n").prefix(22).map { line in
            line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        }
    }
}

nonisolated(unsafe) private var crashFile: Int32 = -1
private let crashFrameCount: Int32 = 40
nonisolated(unsafe) private let crashFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(crashFrameCount))

private func writeCrash(_ text: String) {
    guard crashFile >= 0 else { return }
    ftruncate(crashFile, 0)
    lseek(crashFile, 0, SEEK_SET)
    _ = text.withCString { write(crashFile, $0, strlen($0)) }
}

/// Only plain system calls, because the crash can have happened anywhere.
private func crashSignal(_ number: Int32) {
    // tvOS ends the app as usual after this.
    signal(number, SIG_DFL)
    if crashFile >= 0 {
        ftruncate(crashFile, 0)
        lseek(crashFile, 0, SEEK_SET)
        var digits: (UInt8, UInt8, UInt8, UInt8) = (83, UInt8(48 + number / 10), UInt8(48 + number % 10), 10)
        write(crashFile, &digits, 4)
        backtrace_symbols_fd(crashFrames, backtrace(crashFrames, crashFrameCount), crashFile)
    }
    raise(number)
}

/// What to photograph for a problem report.
struct CrashScreen: View {
    var body: some View {
        TitledPage(title: "Last crash", detail: "AirTV \(EventLog.App.version) (\(EventLog.App.build))", spacing: 6, showsProfile: false) {
            ForEach(Array((CrashNote.lines + EventLog.shared.earlierEvents.suffix(12)).enumerated()), id: \.offset) { line in
                Text(line.element).font(.system(size: 22).monospaced()).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Take a photo of this page") {}.buttonStyle(PillButton())
        }
        .pageLook()
    }
}
