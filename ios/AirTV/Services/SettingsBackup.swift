import Foundation

typealias SettingsBackup = Backup<StremioStore.Source>

/// Exporting everything that this person might want on another device, and importing it. What is in the file is never logged.
extension Home {
    func backup() -> SettingsBackup {
        func filled(_ text: String) -> String? { text.isEmpty ? nil : text }
        var backup = SettingsBackup()
        // Every key is in the file, also one that is not set, so that it can be filled in by hand.
        backup.keys = .init(torBox: app.key, theMovieDatabase: titles.key, traktClientID: trakt.clientID, twitchClientID: app.settings.twitchClientID)
        backup.addons = stremio.forTV.map { .init(name: filled($0.name), address: $0.address) }
        let settings = app.settings
        backup.settings = .init(
            audioLanguage: settings.audioLanguage, subtitleLanguage: settings.subtitleLanguage, mobileData: settings.mobileData.rawValue,
            showHiddenFiles: settings.showHidden, sort: settings.sort.rawValue, library: local.source.rawValue, wakeShortcut: filled(settings.wakeShortcut),
            controlBetweenDevices: settings.sharesPlayback, youTube: settings.youTube, twitch: settings.twitch,
            streamFilter: stremio.filter.count == 0 ? nil : stremio.filter
        )
        backup.localLibrary = local.library.titles.sorted { ($0.name, $0.id.description) < ($1.name, $1.id.description) }
        backup.watching = app.positions.records.values.sorted { ($0.changed, $0.file) > ($1.changed, $1.file) }
        backup.upNext = app.upNext.read > 0 ? app.upNext : nil
        backup.trakt = trakt.known.map { .init(account: $0.account, told: $0.told) }
        backup.sources = stremio.sources
        backup.tracks = app.folderTracks
        backup.titles = titles.known
        #if os(iOS)
        let look = appearance.known
        backup.appearance = look.look
        backup.picture = look.picture
        #endif
        return backup
    }

    /// Adds what is in these parts of a file. Keys, settings and the look take the place of the ones here, and nothing else is removed. The TorBox
    /// key waits for `restoreKey`, because the library is loaded with it. Returns what could not be done.
    func restore(_ backup: SettingsBackup, _ parts: Set<BackupPart>) async -> [String] {
        var problems: [String] = []
        if parts.contains(.addons), let addons = backup.addons {
            let known = addons.filter { StremioRule.normalize($0.address) != nil }
            if known.count < addons.count { problems.append("An addon was left out, because its address is not right.") }
            stremio.restore(addons: known.map { (address: $0.address, name: $0.name ?? "") })
        }
        if parts.contains(.localLibrary), let entries = backup.localLibrary { local.restore(entries) }
        if parts.contains(.watching) {
            // Where a video came from says which title it is, so that comes before how far it was watched.
            if let sources = backup.sources { stremio.restore(sources: sources) }
            app.restore(backup.watching ?? [], backup.upNext, backup.tracks ?? [:])
        }
        let told = parts.contains(.watching) ? backup.trakt.map { (account: $0.account, told: $0.told) } : nil
        trakt.restore(clientID: parts.contains(.keys) ? backup.keys?.traktClientID : nil, told)
        if parts.contains(.keys), let id = backup.keys?.twitchClientID { app.settings.twitchClientID = id }
        if parts.contains(.settings), let settings = backup.settings { await restore(settings) }
        titles.restore(parts.contains(.titles) ? backup.titles : nil, key: parts.contains(.keys) ? backup.keys?.theMovieDatabase : nil)
        #if os(iOS)
        if parts.contains(.appearance), let look = backup.appearance {
            do { try await appearance.restore(look, picture: backup.picture) } catch { problems.append("The wallpaper could not be read, so the appearance stays as it was.") }
        }
        #endif
        return problems
    }

    /// The last step. On a device without a key, AirTV then goes on from its first screen.
    func restoreKey(_ backup: SettingsBackup) async {
        if let key = backup.keys?.torBox { await app.restore(key: key) }
    }

    private func restore(_ given: SettingsBackup.Choices) async {
        let settings = app.settings
        if let language = given.audioLanguage, !language.isEmpty { settings.audioLanguage = language }
        if let language = given.subtitleLanguage { settings.subtitleLanguage = language }
        if let choice = given.mobileData.flatMap(Settings.MobileData.init) { settings.mobileData = choice }
        if let sort = given.sort.flatMap(SortOrder.init) { settings.sort = sort }
        if let source = given.library.flatMap(LibrarySource.init) { local.source = source }
        if let name = given.wakeShortcut { settings.wakeShortcut = name }
        if let isOn = given.controlBetweenDevices { settings.sharesPlayback = isOn }
        if let isOn = given.youTube { settings.youTube = isOn }
        if let isOn = given.twitch { settings.twitch = isOn }
        if let filter = given.streamFilter { stremio.filter = filter }
        if let isShown = given.showHiddenFiles, isShown != settings.showHidden {
            settings.showHidden = isShown
            await app.rebuild()
        }
        #if os(iOS)
        tv.sendChoices()
        #endif
    }
}
