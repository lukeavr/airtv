import Foundation

/// Decides how a video goes to the TV, from the tracks the player has already read.
struct HandoffPlan: Equatable, Sendable {
    struct Track: Equatable, Sendable {
        var codec: String
        var language: String
        var name: String
        var selected: Bool
    }

    enum Refusal: Error, Equatable {
        case sound, picture

        var text: String {
            switch self {
            case .sound: "This video only has DTS or TrueHD sound, which the TV app does not play. You can keep watching here."
            case .picture: "The TV cannot play this kind of video. You can keep watching here."
            }
        }
    }

    /// The place among all audio tracks, counting from 0.
    var audio: Int
    /// The place among the subtitles that the TV can show, or nil when they are off.
    var subtitle: Int?
    /// The chosen subtitles are English pictures, so the TV looks for English ones online that it can show.
    var findsSubtitles = false
    /// What will be different on the TV.
    var notices: [String] = []

    private static let pictures: Set = ["h264", "hevc", "av1", "vp9", "vp8", "mpeg4", "mpeg2video"]
    private static let silentOnTV: Set = ["dts", "truehd", "mlp"]
    static let imageSubtitles: Set = ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"]

    /// An Apple TV plays with the same player as this device, so nothing has to change for it.
    init(audio: [Track], subtitles: [Track]) {
        self.audio = audio.firstIndex(where: \.selected) ?? 0
        subtitle = subtitles.firstIndex(where: \.selected)
    }

    /// For the LG TV.
    init(picture: String, audio tracks: [Track], subtitles: [Track]) throws(Refusal) {
        // An unknown picture is tried, because the TV says so itself when it cannot play it.
        guard picture.isEmpty || Self.pictures.contains(picture) else { throw .picture }

        let chosen = tracks.firstIndex(where: \.selected) ?? 0
        audio = chosen
        if tracks.indices.contains(chosen), Self.silentOnTV.contains(tracks[chosen].codec) {
            let playable = tracks.indices.filter { !Self.silentOnTV.contains(tracks[$0].codec) }
            let sameLanguage = playable.first { TrackChoice.same(tracks[$0].language, tracks[chosen].language) }
            guard let other = sameLanguage ?? playable.first else { throw .sound }
            audio = other
            let language = TrackChoice.name(of: tracks[other].language)
            notices.append("The TV cannot play the chosen sound, so it uses \(language.map { "another \($0) track" } ?? "another track").")
        }

        let text = subtitles.filter { !Self.imageSubtitles.contains($0.codec) }
        subtitle = text.firstIndex(where: \.selected)
        if subtitle == nil, let image = subtitles.first(where: \.selected) {
            findsSubtitles = TrackChoice.isEnglish(image.language)
            notices.append("These subtitles are pictures, which the TV app cannot show." + (findsSubtitles ? " It looks for others online." : ""))
        }
    }
}

/// How long the TV needs to load, so that it can start where the iPad will be by then.
struct LoadTimes: Codable, Equatable, Sendable {
    private var usual: [Double] = []
    private var afterWaking: [Double] = []

    private static let kept = 5
    /// The TV needs about a second to move once it is ready, and loading takes longer at times.
    private static let spare = 2.5
    private static let firstGuess = 7.0

    mutating func add(_ time: Double, woken: Bool) {
        if woken { afterWaking = (afterWaking + [time]).suffix(Self.kept) } else { usual = (usual + [time]).suffix(Self.kept) }
    }

    func lead(woken: Bool) -> Double {
        let times = woken && !afterWaking.isEmpty ? afterWaking : usual
        // The slowest one counts, because arriving early costs nothing: the video plays on here until then.
        return times.max().map { $0 + Self.spare } ?? Self.firstGuess
    }
}
