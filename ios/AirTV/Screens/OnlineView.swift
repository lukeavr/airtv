import SwiftUI

/// YouTube and Twitch, each with its own site for browsing. What is chosen there plays in AirTV, or on the TV.
struct OnlineView: View {
    @Environment(Navigation.self) private var navigation
    @AppStorage("onlineSite") private var site = OnlineSite.youTube

    var body: some View {
        let web = SiteWeb.of(site)
        VStack(spacing: 0) {
            Picker("Site", selection: $site) {
                ForEach(OnlineSite.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            SiteBrowser(web: web)
            siteControls(site, web)
        }
        .placeBackground()
        .placeTitle("Online")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Back", systemImage: "chevron.left") { web.view.goBack() }.disabled(!web.canGoBack)
                Button("Home of \(site.title)", systemImage: "house") { web.goHome() }
                Button("Reload", systemImage: "arrow.clockwise") { web.reload() }
            }
        }
        .onAppear {
            SiteWeb.of(.youTube).opens = { YouTubeOnTV.shared.takes($0) }
            SiteWeb.of(.twitch).opens = { url in
                guard let channel = TwitchChannel(site: url) else { return false }
                navigation.open(channel)
                return true
            }
        }
        // Sound from a page that cannot be seen. YouTube plays on.
        .onDisappear { SiteWeb.of(.twitch).pause() }
    }

    /// What AirTV adds under a site's page.
    @ViewBuilder
    private func siteControls(_ site: OnlineSite, _ web: SiteWeb) -> some View {
        switch site {
        case .youTube: YouTubeSiteControls(web: web)
        case .twitch: EmptyView()
        }
    }
}
