import SwiftUI

/// Shares the problem report as a text file.
///
/// It opens iOS's share options itself, from the row that was tapped. `ShareLink` stopped showing them once Settings became a place in the
/// bottom bar, and it also read the whole report again each time Settings was drawn.
struct ReportShareButton: View {
    @State private var anchor = ShareAnchor()
    @State private var failed = false

    var body: some View {
        Button("Share a problem report", systemImage: "square.and.arrow.up") {
            do { try anchor.share(EventLog.shared.report) } catch { failed = true }
        }
        .background { ShareAnchorView(anchor: anchor).accessibilityHidden(true) }
        .alert("The report could not be shared", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again. If it keeps happening, close AirTV and open it once more.")
        }
    }
}

/// Knows where the row is, so that the share options can point at it on the iPad.
@MainActor
final class ShareAnchor {
    private struct NoScreen: Error {}

    weak var view: UIView?

    func share(_ report: String) throws {
        let file = URL.temporaryDirectory.appending(path: "AirTV problem report.txt")
        try Data(report.utf8).write(to: file, options: .atomic)
        try share(file)
    }

    /// `done` is called once the options have closed and the file is no longer needed.
    func share(_ file: URL, done: @escaping @MainActor () -> Void = {}) throws {
        guard let view, var screen = view.window?.rootViewController else { throw NoScreen() }
        while let next = screen.presentedViewController, !next.isBeingDismissed { screen = next }
        let options = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        options.completionWithItemsHandler = { activity, isDone, _, _ in
            // Leaving one of the options goes back to the others, which still need the file.
            if isDone || activity == nil { MainActor.assumeIsolated { done() } }
        }
        // The iPad shows the options in a popover, which has to know where it belongs. The place is measured in the screen's own view,
        // because the row can be replaced while the popover is open.
        options.popoverPresentationController?.sourceView = screen.view
        options.popoverPresentationController?.sourceRect = view.convert(view.bounds, to: screen.view)
        screen.present(options, animated: true)
    }
}

struct ShareAnchorView: UIViewRepresentable {
    var anchor: ShareAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}
