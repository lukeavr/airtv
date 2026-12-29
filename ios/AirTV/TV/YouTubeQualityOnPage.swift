import WebKit

/// The quality of the video on YouTube's own page, for a remote on another device.
extension YouTubePage {
    /// The names to choose from and the one that was chosen here. Nil when the player offers no choice, as Apple's own streams do not.
    func qualities() async -> (names: [String], now: String)? {
        let script = """
        (() => {
          \(Self.findPlayer)
          const player = findPlayer();
          const levels = player && player.getAvailableQualityLevels ? player.getAvailableQualityLevels() || [] : [];
          return { levels: [...levels], chosen: (player && player.airtvQuality) || 'auto' };
        })()
        """
        guard let answer = try? await view.evaluateJavaScript(script) as? [String: Any], let levels = answer["levels"] as? [String] else { return nil }
        let names = YouTubeQuality.names(ofWords: levels)
        guard names.count > 1 else { return nil }
        let chosen = YouTubeQuality.names(ofWords: [answer["chosen"] as? String ?? ""]).first
        return (names, chosen ?? YouTubeQuality.automatic)
    }

    func choose(quality name: String) async {
        guard let word = YouTubeQuality.word(ofName: name) else { return }
        let script = """
        (() => {
          \(Self.findPlayer)
          const player = findPlayer();
          if (!player) return false;
          player.airtvQuality = '\(word)';
          if (player.setPlaybackQualityRange) player.setPlaybackQualityRange('\(word)', '\(word)');
          if (player.setPlaybackQuality) player.setPlaybackQuality('\(word)');
          return true;
        })()
        """
        _ = try? await view.evaluateJavaScript(script)
    }
}
