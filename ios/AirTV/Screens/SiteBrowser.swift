import SwiftUI
import WebKit

/// The sites that can be browsed in AirTV.
enum OnlineSite: String, CaseIterable, Identifiable {
    case youTube, twitch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .youTube: "YouTube"
        case .twitch: "Twitch"
        }
    }

    var home: URL {
        switch self {
        case .youTube: URL(string: "https://m.youtube.com/")!
        case .twitch: URL(string: "https://m.twitch.tv/")!
        }
    }
}

extension Settings {
    func isOn(_ site: OnlineSite) -> Bool {
        switch site {
        case .youTube: youTube
        case .twitch: twitch
        }
    }
}

/// One site's own pages. It stays as long as AirTV is open, so that a page and its place are still there after a visit to another part of the app.
/// The sign-in is kept by iOS, as in a browser. AirTV does not read it.
@MainActor
@Observable
final class SiteWeb: NSObject {
    private static var all: [OnlineSite: SiteWeb] = [:]

    static func of(_ site: OnlineSite) -> SiteWeb {
        if let web = all[site] { return web }
        let web = SiteWeb(site)
        all[site] = web
        return web
    }

    /// For when a video or channel starts in AirTV's own player.
    static func pauseAll() { all.values.forEach { $0.pause() } }

    /// For a site that was switched off. The sign-in stays with iOS.
    static func close(_ site: OnlineSite) {
        all[site]?.view.stopLoading()
        all[site]?.pause()
        all[site] = nil
    }

    let site: OnlineSite
    @ObservationIgnored let view: WKWebView
    private(set) var canGoBack = false
    private(set) var isLoading = false
    private(set) var hasFailed = false
    private(set) var address: URL?
    /// Gets every address that the site goes to. Return true when AirTV opens it itself. The page then stays where it was.
    @ObservationIgnored var opens: (URL) -> Bool = { _ in false }

    @ObservationIgnored private var watches: [NSKeyValueObservation] = []

    private init(_ site: OnlineSite) {
        self.site = site
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        // A video that comes back from the TV starts without another tap.
        if site == .youTube { settings.mediaTypesRequiringUserActionForPlayback = [] }
        if site == .twitch {
            // AirTV plays the streams, so the previews on the page stay still.
            settings.mediaTypesRequiringUserActionForPlayback = .all
            // Twitch refuses to sign in with a browser that it does not know. This is the end of what Safari sends.
            settings.applicationNameForUserAgent = "Version/27.2 Mobile/15E148 Safari/604.1"
        }
        view = WKWebView(frame: .zero, configuration: settings)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        watches = [
            view.observe(\.canGoBack) { [weak self] _, _ in Task { @MainActor in self?.read() } },
            view.observe(\.isLoading) { [weak self] _, _ in Task { @MainActor in self?.read() } },
            // Both sites change pages without loading anything, so the address itself is watched too.
            view.observe(\.url) { [weak self] _, _ in Task { @MainActor in self?.moved() } },
        ]
    }

    /// Opens the site's first page, unless one is open.
    func start() { if view.url == nil { goHome() } }

    func goHome() {
        hasFailed = false
        view.load(URLRequest(url: site.home))
    }

    func reload() {
        hasFailed = false
        if view.url == nil { goHome() } else { view.reload() }
    }

    func pause() { view.pauseAllMediaPlayback(completionHandler: nil) }

    private func read() { (canGoBack, isLoading) = (view.canGoBack, view.isLoading) }

    private func moved() {
        address = view.url
        guard let url = view.url, opens(url) else { return }
        pause()
        if view.canGoBack { view.goBack() } else { goHome() }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        // A page that was left before it had loaded, or that AirTV opened itself.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" { return }
        hasFailed = true
        EventLog.shared.add("Online: \(site.title) did not load, \(error.code)")
    }
}

extension SiteWeb: WKNavigationDelegate, WKUIDelegate {
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        // Links that open another app, such as the site's own one.
        guard ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return decisionHandler(.cancel) }
        if action.targetFrame?.isMainFrame ?? true, opens(url) {
            pause()
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    /// A page that asks for a new window, such as some sign-ins, opens in the same one.
    func webView(_ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        view.load(action.request)
        return nil
    }

    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { hasFailed = false }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { view.reload() }
}

/// Shows a site's page.
struct SiteBrowser: View {
    var web: SiteWeb

    var body: some View {
        Page(view: web.view)
            .id(web.site)
            .overlay {
                if web.hasFailed {
                    ContentUnavailableView {
                        Label("\(web.site.title) did not load", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("Check your connection and try again.")
                    } actions: {
                        Button("Try again") { web.reload() }
                    }
                    .background(Color(.systemBackground))
                } else if web.isLoading {
                    ProgressView().controlSize(.large).allowsHitTesting(false)
                }
            }
            .onAppear { web.start() }
    }

    private struct Page: UIViewRepresentable {
        var view: WKWebView
        func makeUIView(context: Context) -> WKWebView { view }
        func updateUIView(_ view: WKWebView, context: Context) {}
    }
}
