import Foundation

/// Messages between this app and AirTV on the TV. They match `shared/protocol.ts`.
enum Message {
    static let version = 1

    struct Envelope<Body: Encodable>: Encodable {
        var v = Message.version
        var type: String
        var id: String
        var body: Body
    }

    struct Header: Decodable {
        var type: String
        var id: String
    }

    struct Content<Body: Decodable>: Decodable {
        var body: Body
    }

    struct Empty: Codable {}
    struct Rename: Codable { var tvName: String }
    struct Positions: Codable { var records: [PositionRecord] }
    struct Problem: Codable { var code: String }
    struct PairStart: Codable { var deviceId: String; var deviceName: String }
    struct PairCode: Codable { var code: String }
    struct PairDone: Codable {
        var tvId: String
        var tvName: String
        var secret: String
        var profiles: [Profile]?
        var profile: Profile?
        var group: String?
    }
    struct Hello: Codable { var deviceId: String; var secret: String; var time: Double; var lastSync: Double }
    struct KeySet: Codable { var torboxKey: String }
    struct StremioSet: Codable { var addons: [StremioEntry] }
    struct Started: Codable { var file: String; var position: Double; var loadTime: Double? }
    struct Failed: Codable { var file: String; var reason: String }

    /// Everyone who uses the TV, as they are now.
    struct Profiles: Codable, Equatable {
        var profiles: [Profile]
        /// The one that this device is linked to. Nil until it has chosen one.
        var profile: Profile?
        /// A key that only the devices of this profile have, with which they recognise each other.
        var group: String?
    }

    /// Links this device to a profile of the TV, or to a new one.
    struct ProfileSet: Codable { var id: String?; var name: String? }
    struct ProfileDone: Codable { var profile: Profile }

    struct Welcome: Codable {
        var tvName: String
        var appVersion: String
        /// The TV's clock, in milliseconds since 1970.
        var time: Double
        var state: State
        var appOpen: Bool
        var hasKey: Bool
        var storage: String?
        /// The version of the library that the TV has. Nil when AirTV on the TV is too old to show one.
        var library: String?
        /// Whether the TV tells Trakt by itself. Nil when AirTV on the TV is too old to do so.
        var trakt: Bool?
        /// The Stremio addons the TV has. Nil when AirTV on the TV is too old to keep any.
        var stremio: [StremioEntry]?
        /// Whether the TV shares its addons in both directions. Nil when AirTV on the TV is too old for that.
        var sharesAddons: Bool? = nil
        /// When the look that the TV has was changed, or 0. Nil when AirTV on the TV is too old to take one.
        var look: Double?
        /// `appletv` for an Apple TV. Nil for an LG TV.
        var kind: String?
        /// The app's own ID on an Apple TV, for opening it from here. The tool that installs AirTV can change it.
        var app: String?
        /// The Apple TV has lost its watch positions, because it had to make space, so it needs all of them again.
        var isEmpty: Bool?
        /// Everyone who uses the TV. Nil when AirTV on the TV is too old to have profiles.
        var profiles: [Profile]?
        /// The one that this device is linked to. Nil until it has chosen one.
        var profile: Profile?
        /// A key that only the devices of this profile have, with which they recognise each other.
        var group: String?
    }

    /// Choices of this device that an Apple TV follows, because it chooses tracks itself.
    struct Choices: Codable, Equatable {
        var audioLanguage: String
        var subtitleLanguage: String
        var showHidden: Bool
    }

    /// Which online services the TV shows. The TV keeps the newest choice.
    struct Online: Codable, Equatable {
        /// The button that opens YouTube's own app.
        var youTube: Bool
        /// The page for Twitch's live channels. An app from before 0.35 does not say.
        var twitch: Bool?
        /// The number of the owner's own application at Twitch, for signing in on the TV. Left out when this device has none.
        var twitchClient: String?
        /// Milliseconds since 1970.
        var changed: Double
    }

    /// The accent and wallpaper of this device. The TV keeps the newest one.
    struct Look: Codable, Equatable {
        /// Such as `#FFB020`.
        var accent: String
        /// Text on the accent.
        var onAccent: String
        /// A small frosted JPEG as Base64, or empty for the plain background.
        var picture: String
        /// Whether a title's page continues its picture as a frosted background.
        var art: Bool
        /// Milliseconds since 1970.
        var changed: Double
    }

    /// One Stremio addon, with its address and the name from its manifest.
    struct StremioEntry: Codable, Equatable {
        var address: String
        var name: String = ""
    }

    /// The TV's own sign-in to Trakt. Without tokens, the TV signs out.
    struct TraktSet: Codable {
        var clientId = ""
        var access = ""
        var refresh = ""
        /// Seconds.
        var expiresIn = 0.0
    }

    struct TraktState: Codable { var signedIn: Bool }

    struct Track: Codable, Equatable { var language: String; var name: String; var format: String }
    struct Tracks: Codable, Equatable { var audio: [Track] = []; var text: [Track] = [] }
    struct FileRef: Codable, Equatable { var file: String; var title: String }

    /// Where a video that came from an addon came from. The TV uses it for skip times and the next episode.
    struct StreamSource: Codable, Equatable {
        /// The same values as `Guess.Kind`. It is defined here so that the connection check compiles without the guessing code.
        enum Kind: String, Codable { case movie, show }

        var id: String
        var name: String
        var kind: Kind
        var season: Int?
        var episode: Int?
        var provider: String?
        /// The addon's own link, for a video that plays through the addon. It can hold the addon's settings, so it is never logged.
        var link: String?
        /// The name of the video's file, when the addon says it.
        var fileName: String?
    }

    struct Handoff: Codable {
        var file: String
        var link: String
        var title: String
        var folder = ""
        var position: Double
        var duration: Double
        var audio = 0
        var subtitle = "off"
        var srt: [FileRef] = []
        var next: [FileRef] = []
        var tracks = Tracks()
        var deviceName: String
        /// When this device reaches `position`, on the TV's clock.
        var playAt: Double?
        /// Where the video came from, when its title is not in the library on the TV.
        var source: StreamSource? = nil
        /// Take the place of a video of another profile. Without this, the TV refuses the video while one plays.
        var replaces: Bool? = nil
    }

    struct State: Codable, Equatable {
        var status: String
        var file: String?
        var title: String?
        var folder: String?
        var position: Double
        var duration: Double
        var audio: Int
        var subtitle: String
        var tracks: Tracks
        /// Where a video that plays through an addon came from, so that another device can take it over.
        var source: StreamSource? = nil
        /// The name of another profile whose video plays there. What it is stays with that profile.
        var busy: String? = nil
        /// The qualities to choose from. Nil where there is no choice.
        var quality: Quality? = nil
    }

    struct Quality: Codable, Equatable {
        /// Such as "1080p60", best first.
        var names: [String]
        /// The one in use.
        var now: String
    }

    struct Control: Encodable {
        enum Value: Encodable {
            case number(Double)
            case text(String)

            func encode(to encoder: Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case .number(let value): try container.encode(value)
                case .text(let value): try container.encode(value)
                }
            }
        }

        var action: String
        var value: Value?
    }
}
