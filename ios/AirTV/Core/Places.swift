import Foundation

/// The places of the app.
enum LibrarySection: Hashable, CaseIterable {
    case library, explore, continueWatching, recent, folders, youTube, twitch, settings

    var title: String {
        switch self {
        case .library: "Library"
        case .explore: "Explore"
        case .continueWatching: "Continue Watching"
        case .recent: "Recently added"
        case .folders: "Folders"
        case .youTube: "YouTube"
        case .twitch: "Twitch"
        case .settings: "Settings"
        }
    }

    /// The short name used under the bottom bar's icon.
    var barTitle: String {
        switch self {
        case .continueWatching: "Watching"
        case .recent: "Recent"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .library: "play.square"
        case .explore: "safari"
        case .continueWatching: "clock"
        case .recent: "text.line.first.and.arrowtriangle.forward"
        case .folders: "folder"
        case .youTube: "play.tv"
        case .twitch: "dot.radiowaves.left.and.right"
        case .settings: "slider.horizontal.3"
        }
    }
}

/// Which places stand in the bottom bar, and which open from More after them.
struct BarPlaces: Equatable {
    var bar: [LibrarySection]
    /// From top to bottom. Settings is nearest to the bar, so one swipe reaches it.
    var more: [LibrarySection]

    /// YouTube and Twitch take the place of Continue Watching, which then moves to More.
    init(youTube: Bool, twitch: Bool) {
        let sites: [LibrarySection] = (youTube ? [.youTube] : []) + (twitch ? [.twitch] : [])
        bar = [.library, .explore] + (sites.isEmpty ? [.continueWatching] : sites)
        more = (sites.isEmpty ? [] : [.continueWatching]) + [.recent, .folders, .settings]
    }

    /// Whether the place can be reached. A switched off site cannot.
    func contains(_ place: LibrarySection) -> Bool { bar.contains(place) || more.contains(place) }
}
