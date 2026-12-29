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

    /// The site's page if it has been opened, without opening it.
    static func opened(_ site: OnlineSite) -> SiteWeb? { all[site] }

    /// For when a video or channel starts in AirTV's own player.
    static func pauseAll() {
        all.values.forEach { $0.pause() }
        if let web = all[.youTube] { Task { await YouTubePage(view: web.view).closeSmallWindow() } }
    }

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
    /// Whether YouTube gets dark pages. The other sites follow the system by themselves.
    @ObservationIgnored private var isDark = UITraitCollection.current.userInterfaceStyle == .dark
    /// The site that was chosen by hand. Nil keeps to the one that YouTube gives this device.
    private var wantsDesktop: Bool?
    /// The other site loads, so its first address is not a new choice of a video.
    @ObservationIgnored private var isSwitching = false
    /// The kind of name that the web view has now. Nil before the first page.
    @ObservationIgnored private var named: Name?
    /// The page that waits until the name is set.
    @ObservationIgnored private var waiting: URLRequest?
    /// The web view's own name, without anything from AirTV.
    @ObservationIgnored private var ownName: String?

    private enum Name { case app, safari, phone, desktop }
    private static let desktopKey = "youTubeDesktopSite"
    private static var savedDesktop: Bool? { UserDefaults.standard.object(forKey: desktopKey) as? Bool }

    /// The site to open YouTube's pages on.
    static var youTubeHost: String { YouTubeSite.host(isDesktop: savedDesktop ?? false) }

    private init(_ site: OnlineSite) {
        self.site = site
        wantsDesktop = site == .youTube ? Self.savedDesktop : nil
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        // A video that comes back from the TV starts without another tap.
        if site == .youTube {
            settings.mediaTypesRequiringUserActionForPlayback = []
            // Full screen is Apple's video player, not a page that fills the screen.
            settings.preferences.isElementFullscreenEnabled = false
            settings.userContentController.addUserScript(.init(source: YouTubePage.fullScreen, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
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
    func start() { if view.url == nil, waiting == nil { goHome() } }

    func goHome() {
        hasFailed = false
        let home = site == .youTube ? URL(string: "https://\(Self.youTubeHost)/") : nil
        view.load(URLRequest(url: home ?? site.home))
    }

    // MARK: YouTube's desktop site

    /// Whether the desktop site is on, by choice or because YouTube gave it to this device.
    var isDesktop: Bool { wantsDesktop ?? address.flatMap(YouTubeSite.isDesktop) ?? false }

    /// Changes between YouTube's two sites, and remembers it. The page stays the same, and a video goes on from its place.
    func switchDesktop() {
        guard site == .youTube else { return }
        let isDesktop = !self.isDesktop
        wantsDesktop = isDesktop
        UserDefaults.standard.set(isDesktop, forKey: Self.desktopKey)
        EventLog.shared.add("Online: YouTube's \(isDesktop ? "desktop" : "phone") site")
        // A page of Google's sign-in stays as it is.
        guard let url = view.url, YouTubeSite.isDesktop(url) != nil else { return }
        Task {
            let page = YouTubePage(view: view)
            let place = await page.place()
            await page.closeSmallWindow()
            let video = YouTubeVideo(url.absoluteString)
            // The TV has this video, and a page that opens would play it here as well.
            if let video, video.id == YouTubeOnTV.shared.video, place?.isPlaying != true { return goHome() }
            let position = place.flatMap { $0.video == video?.id && !$0.isLive && !$0.isAdvert ? $0.position : nil } ?? 0
            guard let new = YouTubeSite.address(url, isDesktop: isDesktop, position: position) else { return goHome() }
            isSwitching = true
            view.load(URLRequest(url: new))
        }
    }

    func reload() {
        hasFailed = false
        if view.url == nil { goHome() } else { view.reload() }
    }

    func pause() { view.pauseAllMediaPlayback(completionHandler: nil) }

    private func read() { (canGoBack, isLoading) = (view.canGoBack, view.isLoading) }

    /// Changes the page on show at once. Pages that load later read the cookie.
    func follow(isDark: Bool) {
        guard site == .youTube, isDark != self.isDark || view.url != nil else { return }
        self.isDark = isDark
        let script = "if (/(^|\\.)youtube\\.com$/.test(location.hostname)) document.documentElement.toggleAttribute('dark', \(isDark)); true"
        view.evaluateJavaScript(script, completionHandler: nil)
        Task { await keepTheme() }
    }

    private func keepTheme() async {
        let store = view.configuration.websiteDataStore.httpCookieStore
        let old = await store.allCookies().first { $0.name == "PREF" && $0.domain.hasSuffix("youtube.com") }
        let new = YouTubeSite.preferences(old?.value ?? "", isDark: isDark)
        guard new != old?.value, let cookie = HTTPCookie(properties: [
            .name: "PREF", .value: new, .domain: ".youtube.com", .path: "/", .secure: "TRUE", .expires: Date.now.addingTimeInterval(365 * 86400),
        ]) else { return }
        await store.setCookie(cookie)
    }

    /// YouTube's pages need another name for the browser than Google's sign-in, and the name has to be there before a page is asked for.
    /// Returns true when the page is opened again with the right one.
    private func renames(for request: URLRequest) -> Bool {
        guard site == .youTube, request.httpMethod ?? "GET" == "GET", let host = request.url?.host(),
              let isYouTube = YouTubeSite.isYouTube(host) else { return false }
        let wanted = self.name(isYouTube)
        if waiting != nil {
            waiting = request
            return true
        }
        guard wanted != named else { return false }
        waiting = request
        Task {
            if ownName == nil { ownName = try? await view.evaluateJavaScript("navigator.userAgent") as? String }
            let device = UIDevice.current
            let safari = YouTubeSite.safari(system: device.systemVersion, isPad: device.userInterfaceIdiom == .pad)
            await keepTheme()
            // Another page can have been chosen meanwhile.
            guard let request = waiting else { return }
            let new = self.name(request.url?.host().flatMap(YouTubeSite.isYouTube) ?? isYouTube)
            view.customUserAgent = switch new {
            case .app: nil
            case .safari: ownName.map { $0 + " " + safari }
            case .phone, .desktop: YouTubeSite.browser(isDesktop: new == .desktop, system: device.systemVersion, isPad: device.userInterfaceIdiom == .pad)
            }
            (named, waiting) = (new, nil)
            view.load(request)
        }
        return true
    }

    private func name(_ isYouTube: Bool) -> Name {
        guard isYouTube else { return .app }
        guard let wantsDesktop else { return .safari }
        return wantsDesktop ? .desktop : .phone
    }

    private func moved() {
        address = view.url
        guard let url = view.url, !isSwitching, opens(url) else { return }
        pause()
        if view.canGoBack { view.goBack() } else { goHome() }
    }

    private func failed(_ error: Error) {
        let error = error as NSError
        if error.code != NSURLErrorCancelled, error.domain != "WebKitErrorDomain" { isSwitching = false }
        // A page that was left before it had loaded, or that AirTV opened itself.
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" { return }
        hasFailed = true
        EventLog.shared.add("Online: \(site.title) did not load, \(error.code)")
    }
}

extension SiteWeb: WKNavigationDelegate, WKUIDelegate {
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel, preferences) }
        if let wantsDesktop, url.host().flatMap(YouTubeSite.isYouTube) == true { preferences.preferredContentMode = wantsDesktop ? .desktop : .mobile }
        // Links that open another app, such as the site's own one.
        guard ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else { return decisionHandler(.cancel, preferences) }
        if action.targetFrame?.isMainFrame == true, renames(for: action.request) { return decisionHandler(.cancel, preferences) }
        if action.targetFrame?.isMainFrame ?? true, !isSwitching, opens(url) {
            pause()
            return decisionHandler(.cancel, preferences)
        }
        decisionHandler(.allow, preferences)
    }

    /// A page that asks for a new window, such as some sign-ins, opens in the same one.
    func webView(_ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        view.load(action.request)
        return nil
    }

    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
        hasFailed = false
        guard isSwitching else { return }
        isSwitching = false
        // The page plays on here, so it keeps its next videos too.
        if let url = view.url { YouTubeOnTV.shared.stays(url) }
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { view.reload() }
}

/// Shows a site's page.
struct SiteBrowser: View {
    var web: SiteWeb
    @Environment(\.colorScheme) private var scheme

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
            .onChange(of: scheme, initial: true) { web.follow(isDark: scheme == .dark) }
    }

    private struct Page: UIViewRepresentable {
        var view: WKWebView
        func makeUIView(context: Context) -> WKWebView { view }
        func updateUIView(_ view: WKWebView, context: Context) {}
    }
}
