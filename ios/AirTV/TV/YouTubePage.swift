import WebKit

/// Reads and works the player on YouTube's own page.
@MainActor
struct YouTubePage {
    var view: WKWebView

    /// Finds YouTube's player in every script here. The desktop site has a second one for Shorts, and keeps the other one hidden behind it.
    static let findPlayer = """
    const findPlayer = () => {
      const all = [...document.querySelectorAll('#movie_player, #shorts-player')];
      if (all.length < 2) return all[0] || null;
      const id = (location.pathname.match(/^\\/(?:shorts|live)\\/([\\w-]+)/) || [])[1] || new URLSearchParams(location.search).get('v');
      const plays = (player) => { const video = player.querySelector('video'); return !!video && !video.paused && !video.ended; };
      return all.find((player) => id && player.getVideoData && (player.getVideoData() || {}).video_id === id) || all.find(plays) || all[0];
    };
    """

    /// Makes sure that YouTube's full screen button opens Apple's video player. YouTube does that by itself where a page cannot fill the
    /// screen. Should the button do something else, this opens the player a moment later.
    static let fullScreen = """
    (() => {
    \(findPlayer)
    document.addEventListener('click', (event) => {
      const button = event.target.closest && event.target.closest('button, [role="button"]');
      if (!button || !/full.?screen/i.test(button.className + ' ' + (button.getAttribute('aria-label') || ''))) return;
      setTimeout(() => {
        const video = (findPlayer() || document).querySelector('video');
        if (!video || video.webkitDisplayingFullscreen || !video.webkitEnterFullscreen) return;
        try { video.webkitEnterFullscreen(); } catch (error) {}
      }, 400);
    }, true);
    })();
    """

    struct Place {
        var video: String
        var title: String
        var position: Double
        /// 0 when it is not known, and for a live video.
        var duration: Double
        var isPlaying: Bool
        var isLive: Bool
        /// An advert plays before or in the video, so `position` is the advert's.
        var isAdvert: Bool
        /// Picture in picture.
        var isInSmallWindow: Bool
    }

    /// Nil when the page has no player.
    func place() async -> Place? {
        let script = """
        (() => {
          \(Self.findPlayer)
          const player = findPlayer();
          const video = (player || document).querySelector('video');
          if (!video) return {};
          const data = player && player.getVideoData ? player.getVideoData() || {} : {};
          return {
            title: String(data.title || document.title.replace(/ - YouTube$/, '')), duration: isFinite(video.duration) ? video.duration : 0,
            video: String(data.video_id || ''), position: video.currentTime || 0, playing: !video.paused && !video.ended,
            live: !!data.isLive || video.duration === Infinity, advert: !!player && player.classList.contains('ad-showing'),
            small: video.webkitPresentationMode === 'picture-in-picture',
          };
        })()
        """
        guard let answer = try? await view.evaluateJavaScript(script) as? [String: Any], let position = answer["position"] as? Double else { return nil }
        let named = answer["video"] as? String ?? ""
        // The page's address names the video too, should YouTube's player change.
        let video = named.isEmpty ? view.url.flatMap { YouTubeVideo($0.absoluteString)?.id } : named
        guard let video else { return nil }
        let isLive = answer["live"] as? Bool ?? false
        return Place(
            video: video, title: answer["title"] as? String ?? "", position: position, duration: isLive ? 0 : answer["duration"] as? Double ?? 0,
            isPlaying: answer["playing"] as? Bool ?? false, isLive: isLive, isAdvert: answer["advert"] as? Bool ?? false,
            isInSmallWindow: answer["small"] as? Bool ?? false
        )
    }

    /// Stops the player, and looks whether it stays stopped, because YouTube can start it again by itself. Returns whether it did.
    /// `canBeCancelled` leaves the player alone as soon as the task is cancelled.
    func pause(canBeCancelled: Bool = false) async -> Bool {
        let script = """
        (() => {
          const players = [...document.querySelectorAll('#movie_player, #shorts-player')];
          const videos = [...document.querySelectorAll('video')];
          const plays = videos.some((video) => !video.paused && !video.ended);
          if (plays) players.forEach((player) => { if (player.pauseVideo) player.pauseVideo(); });
          videos.forEach((video) => video.pause());
          return plays;
        })()
        """
        var quiet = 0
        for _ in 0..<12 {
            if canBeCancelled, Task.isCancelled { return false }
            await view.pauseAllMediaPlayback()
            let plays = (try? await view.evaluateJavaScript(script) as? Bool) ?? false
            quiet = plays ? 0 : quiet + 1
            if quiet == 4 { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    func play() async { await run("if (p && p.playVideo) p.playVideo(); if (v && v.paused) { const start = v.play(); if (start) start.catch(() => {}); }") }

    /// Goes on at the live moment.
    func goLive() async {
        await run("if (v && v.seekable.length) v.currentTime = v.seekable.end(v.seekable.length - 1);")
        await play()
    }

    /// `p` is YouTube's player, and `v` its video.
    private func run(_ script: String) async {
        _ = try? await view.evaluateJavaScript(
            "(() => { \(Self.findPlayer) const p = findPlayer(); const v = (p || document).querySelector('video'); \(script) return true; })()"
        )
    }

    func seek(to position: Double) async {
        await run("if (v) v.currentTime = \(position);")
    }

    // MARK: Picture in picture

    /// Puts the video in iOS's small window, or back on the page. iOS allows this only while AirTV is on screen, and takes it as a tap,
    /// so it has to come from a button. A page's video cannot go there by itself when AirTV is left, unless it fills the screen.
    /// Returns nil when the page has no video that can do it.
    func toggleSmallWindow() async -> Bool? {
        let script = """
        (() => {
          \(Self.findPlayer)
          const video = (findPlayer() || document).querySelector('video');
          const name = 'picture-in-picture';
          if (!video || !video.webkitSetPresentationMode) return 'none';
          if (video.webkitPresentationMode === name) { video.webkitSetPresentationMode('inline'); return 'closed'; }
          if (video.webkitSupportsPresentationMode && !video.webkitSupportsPresentationMode(name)) return 'none';
          video.disablePictureInPicture = false;
          video.webkitSetPresentationMode(name);
          return 'opened';
        })()
        """
        let answer = try? await view.evaluateJavaScript(script) as? String
        return answer == nil || answer == "none" ? nil : answer == "opened"
    }

    /// For a video that goes on somewhere else, so that no small window stays behind.
    func closeSmallWindow() async {
        _ = try? await view.evaluateJavaScript("""
        document.querySelectorAll('video').forEach((video) => {
          if (video.webkitPresentationMode === 'picture-in-picture') video.webkitSetPresentationMode('inline');
        }); true
        """)
    }

    func load(_ video: YouTubeVideo) {
        guard let url = URL(string: "https://\(SiteWeb.youTubeHost)/watch?v=\(video.id)" + (video.start > 0 ? "&t=\(video.start)s" : "")) else { return }
        view.load(URLRequest(url: url))
    }
}
