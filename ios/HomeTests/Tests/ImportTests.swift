import Foundation
import Testing
@testable import Homes

/// The real stores, with the settings of one person going to another device. Every key and address is made up.
@Suite("Importing settings")
@MainActor
struct ImportTests {
    private static let movie = TitleSummary(
        id: TitleID(.movie, 603), name: "Made-up", originalName: "Made-up", year: 1999, overview: "", genres: [], rating: nil, poster: nil, backdrop: nil,
        popularity: 0, language: "en", themes: []
    )
    private static let address = "https://addon.example/settings/manifest.json"

    private func record(_ position: Double, _ changed: Double) -> PositionRecord {
        PositionRecord(file: "link:1206:0", title: "Made-up", folder: "", position: position, duration: 1000, watched: false, changed: changed, device: "iPad")
    }

    /// A home with something in every store.
    private func filled(_ id: String) async -> Home {
        let home = Home(id)
        home.local.set(Self.movie, isIn: true)
        home.stremio.restore(addons: [(address: Self.address, name: "Sample")])
        home.stremio.restore(sources: ["link:1206:0": .init(id: "movie:603", name: "Made-up", kind: .movie, provider: "Sample", link: "https://addon.example/play")])
        home.app.merge([record(100, 1000)])
        home.app.remember(in: "folder") { $0.audio = TrackMemory(language: "en", name: "Main") }
        home.app.settings.audioLanguage = "sv"
        home.app.settings.showHidden = true
        home.trakt.restore(clientID: "made-up-client", (account: "someone", told: ["movie:603": 1000]))
        home.titles.restore(nil, key: "made-up-films")
        await home.app.restore(key: "made-up-box")
        return home
    }

    private func moved(_ home: Home, _ edit: (String) -> String = { $0 }) throws -> SettingsBackup {
        try SettingsBackup(file: Data(edit(String(decoding: home.backup().text(), as: UTF8.self)).utf8))
    }

    @Test("Everything reaches a new device, and is still there after AirTV is opened again")
    func newDevice() async throws {
        let backup = try moved(await filled("import-a"))
        let new = Home("import-b")
        #expect(await new.restore(backup, Set(BackupPart.allCases)).isEmpty)
        // The first screen stays until the last step.
        #expect(new.app.key.isEmpty)
        await new.restoreKey(backup)
        for home in [new, Home("import-b")] {
            #expect(home.app.key == "made-up-box")
            #expect(home.titles.key == "made-up-films")
            #expect(home.trakt.clientID == "made-up-client")
            #expect(home.trakt.known?.account == "someone")
            #expect(home.trakt.known?.told == ["movie:603": 1000])
            #expect(!home.trakt.isSignedIn)
            #expect(home.stremio.addons == [StremioRule.normalize(Self.address)])
            #expect(home.stremio.source(of: FileID("link:1206:0")!)?.link == "https://addon.example/play")
            #expect(home.local.contains(Self.movie.id))
            #expect(home.app.positions.records["link:1206:0"]?.position == 100)
            #expect(home.app.continueWatching.count == 1)
            #expect(home.app.folderTracks["folder"]?.audio?.name == "Main")
            #expect(home.app.settings.audioLanguage == "sv")
            #expect(home.app.settings.showHidden)
        }
    }

    @Test("A Client ID changed by hand is used, and nothing else changes")
    func editedKey() async throws {
        let home = await filled("import-c")
        let backup = try moved(home) { $0.replacingOccurrences(of: "made-up-client", with: "another-client") }
        #expect(await home.restore(backup, [.keys]).isEmpty)
        await home.restoreKey(backup)
        #expect(home.trakt.clientID == "another-client")
        #expect(home.trakt.known?.account == "someone")
        #expect(home.app.key == "made-up-box")
        #expect(home.stremio.addons.count == 1)
    }

    @Test("Only the chosen parts are imported, and what is newer here stays")
    func some() async throws {
        let backup = try moved(await filled("import-d"))
        let home = Home("import-e")
        home.app.merge([record(500, 2000)])
        _ = await home.restore(backup, [.watching])
        #expect(home.app.positions.records["link:1206:0"]?.position == 500)
        #expect(home.stremio.addons.isEmpty && home.titles.key.isEmpty && home.trakt.clientID.isEmpty)
        #expect(!home.local.contains(Self.movie.id))
        #expect(home.app.settings.audioLanguage == "en")
    }

    @Test("A time that is still to come does not stay ahead of what is watched next")
    func future() async throws {
        var backup = SettingsBackup()
        backup.watching = [record(100, 9e15)]
        let home = Home("import-f")
        _ = await home.restore(backup, [.watching])
        #expect(home.app.positions.records["link:1206:0"]!.changed <= HomesTests.now())
    }
}
