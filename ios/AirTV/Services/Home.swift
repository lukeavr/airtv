import SwiftUI

/// Everything that belongs to one person: the TorBox library, watch history, sign-ins, keys, addons and choices.
///
/// An iPad or iPhone has one of these. An Apple TV has one for each profile, and one of them is on the screen. Each store works only with the
/// other stores of its own home, so something that still runs when the profile changes finishes in the profile that it was started for.
@MainActor
final class Home {
    /// The first profile, and the only one on an iPad or iPhone. Its files and keys have the names from before there were profiles, so nothing
    /// had to be moved.
    static let first = Profile.first

    let id: String

    init(_ id: String) { self.id = id }

    // Made when they are first asked for, because some of them ask for others while they are being made.
    private(set) lazy var app = AppModel(self)
    private(set) lazy var titles = TitleStore(self)
    private(set) lazy var local = LocalStore(self)
    private(set) lazy var trakt = TraktStore(self)
    private(set) lazy var stremio = StremioStore(self)
    private(set) lazy var subtitles = SubtitleFinder(self)
    #if os(tvOS)
    private(set) lazy var appearance = Appearance(self)
    private(set) lazy var tv = HomeOnTV(self)
    #else
    var appearance: Appearance { .shared }
    var tv: TVModel { .shared }
    #endif

    // MARK: Names of what is saved

    private var isFirst: Bool { id == Self.first }

    func file<Value: Codable>(_ name: String) -> SavedFile<Value> { SavedFile(isFirst ? name : "profiles/\(id)/\(name)") }
    /// The name of a secret in the Keychain.
    func secret(_ name: String) -> String { isFirst ? name : "profile.\(id).\(name)" }
    /// The name of a choice in the app's preferences.
    func choice(_ name: String) -> String { isFirst ? name : "profile.\(id).\(name)" }

    #if os(tvOS)
    /// Removes everything of a profile. The stores clear what they know of first.
    func erase() {
        app.clearSavedData()
        guard !isFirst else { return }
        let folder = URL.airTV.appending(path: "profiles/\(id)")
        try? FileManager.default.removeItem(at: folder)
        // Something that was still under way can have saved a file after that.
        Task {
            try? await Task.sleep(for: .seconds(60))
            try? FileManager.default.removeItem(at: folder)
        }
        let store = UserDefaults.standard
        for name in store.dictionaryRepresentation().keys where name.hasPrefix("profile.\(id).") { store.removeObject(forKey: name) }
    }
    #endif
}

/// The home on the screen.
@MainActor
@Observable
final class Homes {
    static let shared = Homes()

    private(set) var current: Home

    private init() {
        #if os(tvOS)
        let first = Home(TVModel.shared.activeProfile)
        current = first
        all = [first.id: first]
        #else
        current = Home(Home.first)
        #endif
    }

    #if os(tvOS)
    /// The homes in use since AirTV was opened. A paired device can add to a profile that is not on the screen.
    @ObservationIgnored private var all: [String: Home] = [:]

    func home(_ id: String) -> Home {
        if let known = all[id] { return known }
        let new = Home(id)
        all[id] = new
        return new
    }

    func show(_ id: String) { if id != current.id { current = home(id) } }

    /// Call when another home is on the screen.
    func erase(_ id: String) {
        home(id).erase()
        all[id] = nil
    }
    #endif
}
