import SwiftUI

/// The local library of this device, and whether the Library shows it or TorBox. A TV and its linked devices keep the same titles in step;
/// each of them chooses by itself which library it shows.
@MainActor
@Observable
final class LocalStore {
    /// The one of the profile on the screen.
    static var shared: LocalStore { Homes.shared.current.local }
    @ObservationIgnored private let home: Home

    private struct Saved: Codable {
        var library = LocalLibrary()
        var source = LibrarySource.local
    }

    private var saved: Saved
    var library: LocalLibrary { saved.library }
    var source: LibrarySource {
        get { saved.source }
        set {
            guard newValue != saved.source else { return }
            saved.source = newValue
            save()
        }
    }

    @ObservationIgnored private let name: String

    // This must not use the other stores, which ask for the library while they are being made.
    init(_ home: Home) {
        let name = "local-library-\(home.id)"
        var saved = Self.load(name) ?? Saved()
        saved.library.prune(now: Self.now)
        (self.home, self.name) = (home, name)
        self.saved = saved
    }

    func contains(_ id: TitleID) -> Bool { library.contains(id) }

    /// Adds a title, or removes it. Nothing changes in TorBox.
    func set(_ title: TitleSummary, isIn: Bool) {
        guard let entry = saved.library.set(title, isIn: isIn, now: Self.now) else { return }
        changed([entry])
    }

    func learn(_ id: TitleID, themes: [String], language: String?) {
        if let entry = saved.library.learn(id, themes: themes, language: language) { changed([entry]) }
    }

    /// Takes in what another device knows, without sending anything. Returns what was new.
    @discardableResult
    func merge(_ entries: [LocalEntry]) -> [LocalEntry] {
        let new = entries.filter { saved.library.put($0) }
        guard !new.isEmpty else { return [] }
        save()
        home.titles.localChanged()
        return new
    }

    /// Adds the titles of a file, here and on the other devices.
    func restore(_ entries: [LocalEntry]) {
        let new = saved.library.restore(entries, now: Self.now)
        if !new.isEmpty { changed(new) }
    }

    func clear() {
        saved = Saved()
        SavedFile<Saved>(name).delete()
        #if os(tvOS)
        UserDefaults.standard.removeObject(forKey: name)
        #endif
    }

    private func changed(_ entries: [LocalEntry]) {
        save()
        home.titles.localChanged()
        home.tv.sendLocal(entries)
    }

    private static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }

    // MARK: Saving

    #if os(tvOS)
    /// An Apple TV may delete an app's files when it needs space, but keeps its preferences. It closes an app whose preferences reach 1 MB,
    /// so a very long list is only in the file. A linked device then brings it back.
    private static let mostInPreferences = 300_000

    private static func load(_ name: String) -> Saved? {
        let kept = UserDefaults.standard.data(forKey: name).flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }
        return kept.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? SavedFile<Saved>(name).load()
    }

    private func save() {
        SavedFile<Saved>(name).save(saved)
        guard let data = try? JSONEncoder().encode(saved), let small = try? (data as NSData).compressed(using: .zlib) as Data,
              small.count < Self.mostInPreferences else {
            // An old copy would be read instead of the file.
            UserDefaults.standard.removeObject(forKey: name)
            return EventLog.shared.add("Local library: too long for the preferences")
        }
        UserDefaults.standard.set(small, forKey: name)
    }
    #else
    private static func load(_ name: String) -> Saved? { SavedFile<Saved>(name).load() }
    private func save() { SavedFile<Saved>(name).save(saved) }
    #endif
}

/// Adds a movie or show to the local library, or removes it once it is there. Something that The Movie Database does not know cannot be added.
struct LibraryButton: View {
    private let id: TitleID?
    private let title: TitleSummary?

    init(_ title: TitleSummary?) { (id, self.title) = (title?.id, title) }

    /// For a title of which only the number may be known. The rest is looked up when it is added.
    init(id: TitleID, _ title: TitleSummary?) { (self.id, self.title) = (id, title) }

    var body: some View {
        if let id {
            let isIn = LocalStore.shared.contains(id)
            Button(isIn ? "Remove from Library" : "Add to Library", systemImage: isIn ? "bookmark.slash" : "bookmark") {
                if let title { return LocalStore.shared.set(title, isIn: !isIn) }
                Task {
                    if let found = await TitleStore.shared.learn(id) { LocalStore.shared.set(found, isIn: !isIn) }
                }
            }
        }
    }
}
