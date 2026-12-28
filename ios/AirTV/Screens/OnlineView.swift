import SwiftUI

/// The site of YouTube or Twitch, for browsing. What is chosen there plays in AirTV, or on the TV.
struct OnlineView: View {
    @Environment(Navigation.self) private var navigation
    var site: OnlineSite

    var body: some View {
        let web = SiteWeb.of(site)
        SiteBrowser(web: web)
            .placeBackground()
            .placeTitle(site.title)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Back", systemImage: "chevron.left") { web.view.goBack() }.disabled(!web.canGoBack)
                    if site == .youTube { YouTubeTVButton(web: web) }
                    Button("Home of \(site.title)", systemImage: "house") { web.goHome() }
                    Button("Reload", systemImage: "arrow.clockwise") { web.reload() }
                }
            }
            .onAppear {
                switch site {
                case .youTube: web.opens = { YouTubeOnTV.shared.takes($0) }
                case .twitch:
                    web.opens = { url in
                        guard let channel = TwitchChannel(site: url) else { return false }
                        navigation.open(channel)
                        return true
                    }
                }
            }
            // Sound from a page that cannot be seen. YouTube plays on.
            .onDisappear { if site == .twitch { web.pause() } }
    }
}
