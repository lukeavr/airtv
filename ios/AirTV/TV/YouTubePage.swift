import WebKit

/// Reads and works the player on YouTube's own page.
@MainActor
struct YouTubePage {
    var view: WKWebView

    /// Makes sure that YouTube's full screen button opens Apple's video player. YouTube does that by itself where a page cannot fill the
    /// screen. Should the button do something else, this opens the player a moment later.
    static let fullScreen = """
    document.addEventListener('click', (event) => {
      const button = event.target.closest && event.target.closest('button, [role="button"]');
      if (!button || !/full.?screen/i.test(button.className + ' ' + (button.getAttribute('aria-label') || ''))) return;
      setTimeout(() => {
        const video = document.querySelector('#movie_player video') || document.querySelector('video');
        if (!video || video.webkitDisplayingFullscreen || !video.webkitEnterFullscreen) return;
        try { video.webkitEnterFullscreen(); } catch (error) {}
      }, 400);
    }, true);
    """

    struct Place {
        var video: String
        var position: Double
        var isPlaying: Bool
        var isLive: Bool
        /// An advert plays before or in the video, so `position` is the advert's.
        var isAdvert: Bool
    }

    /// Nil when the page has no player.
    func place() async -> Place? {
        let script = """
        (() => {
          const player = document.querySelector('#movie_player');
          const video = (player || document).querySelector('video');
          if (!video) return {};
          const data = player && player.getVideoData ? player.getVideoData() || {} : {};
          return {
            video: String(data.video_id || ''), position: video.currentTime || 0, playing: !video.paused && !video.ended,
            live: !!data.isLive || video.duration === Infinity, advert: !!player && player.classList.contains('ad-showing'),
          };
        })()
        """
        guard let answer = try? await view.evaluateJavaScript(script) as? [String: Any], let position = answer["position"] as? Double else { return nil }
        let named = answer["video"] as? String ?? ""
        // The page's address names the video too, should YouTube's player change.
        let video = named.isEmpty ? view.url.flatMap { YouTubeVideo($0.absoluteString)?.id } : named
        guard let video else { return nil }
        return Place(
            video: video, position: position, isPlaying: answer["playing"] as? Bool ?? false,
            isLive: answer["live"] as? Bool ?? false, isAdvert: answer["advert"] as? Bool ?? false
        )
    }

    /// Stops the player, and looks whether it stays stopped, because YouTube can start it again by itself. Returns whether it did.
    func pause() async -> Bool {
        let script = """
        (() => {
          const player = document.querySelector('#movie_player');
          const videos = [...document.querySelectorAll('video')];
          const plays = videos.some((video) => !video.paused && !video.ended);
          if (plays && player && player.pauseVideo) player.pauseVideo();
          videos.forEach((video) => video.pause());
          return plays;
        })()
        """
        var quiet = 0
        for _ in 0..<12 {
            await view.pauseAllMediaPlayback()
            let plays = (try? await view.evaluateJavaScript(script) as? Bool) ?? false
            quiet = plays ? 0 : quiet + 1
            if quiet == 4 { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    func seek(to position: Double) async {
        _ = try? await view.evaluateJavaScript("(() => { const v = document.querySelector('#movie_player video') || document.querySelector('video'); if (v) v.currentTime = \(position); return true; })()")
    }

    func load(_ video: YouTubeVideo) {
        guard let url = URL(string: "https://m.youtube.com/watch?v=\(video.id)" + (video.start > 0 ? "&t=\(video.start)s" : "")) else { return }
        view.load(URLRequest(url: url))
    }
}
