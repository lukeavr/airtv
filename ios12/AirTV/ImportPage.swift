import MobileCoreServices
import UIKit

typealias SettingsBackup = Backup<Source>

extension Backup where Source == AirTVSource {
    /// Everything that this iPad has for another device. What is in the file is never logged.
    static func here() -> SettingsBackup {
        let (model, titles, trakt) = (Model.shared, Titles.shared, TraktAccount.shared)
        // Parts of an import that this app does not use yet go on to the next device.
        var backup = Kept.load() ?? SettingsBackup()
        backup.keys = .init(torBox: model.key, theMovieDatabase: titles.key, traktClientID: trakt.clientID.isEmpty ? nil : trakt.clientID, twitchClientID: backup.keys?.twitchClientID)
        var settings = backup.settings ?? .init()
        (settings.audioLanguage, settings.subtitleLanguage, settings.showHiddenFiles) = (Options.audioLanguage, Options.subtitleLanguage, Options.showHidden)
        (settings.sort, settings.library, settings.streamFilter) = (Options.sort.rawValue, Options.source.rawValue, Addons.shared.filter)
        backup.settings = settings
        var look = backup.appearance ?? .init()
        look.accent = Options.accent
        (look.usesWallpaper, look.frosting) = (Wallpaper.isOn, Options.frost.rawValue)
        (backup.appearance, backup.picture) = (look, Wallpaper.original)
        backup.addons = Addons.shared.all.isEmpty ? nil : Addons.shared.all.map { .init(name: $0.name, address: $0.address) }
        backup.trakt = trakt.known.map { .init(account: $0.account, told: $0.told) }
        backup.localLibrary = model.local.titles.sorted { ($0.name, $0.id.description) < ($1.name, $1.id.description) }
        backup.watching = model.positions.records.values.sorted { ($0.changed, $0.file) > ($1.changed, $1.file) }
        backup.upNext = model.upNext.read > 0 ? model.upNext : nil
        backup.sources = model.sources
        backup.tracks = model.tracks
        backup.titles = titles.known
        return backup
    }

    /// Adds what is in these parts. Keys, settings and the look take the place of the ones here, and nothing else is removed.
    func restore(_ parts: Set<BackupPart>) {
        let model = Model.shared
        Kept.save(self, parts)
        if parts.contains(.localLibrary) { model.restore(local: localLibrary ?? []) }
        if parts.contains(.watching) { model.restore(watching ?? [], upNext, tracks ?? [:], sources ?? [:]) }
        if parts.contains(.addons) { Addons.shared.restore((addons ?? []).map { ($0.address, $0.name ?? "") }) }
        TraktAccount.shared.restore(
            clientID: parts.contains(.keys) ? keys?.traktClientID : nil, parts.contains(.watching) ? trakt.map { ($0.account, $0.told) } : nil
        )
        if parts.contains(.settings), let settings {
            if let filter = settings.streamFilter { Addons.shared.filter = filter }
            if let language = settings.audioLanguage, !language.isEmpty { Options.audioLanguage = language }
            if let language = settings.subtitleLanguage { Options.subtitleLanguage = language }
            if let sort = settings.sort.flatMap(SortOrder.init) { Options.sort = sort }
            if let source = settings.library.flatMap(LibrarySource.init) { Options.source = source }
            if let isShown = settings.showHiddenFiles, isShown != Options.showHidden {
                Options.showHidden = isShown
                model.rebuild()
            }
            TV.shared.sendChoices()
        }
        let hasNewLook = parts.contains(.appearance)
        if hasNewLook {
            if let accent = appearance?.accent, Theme.accents.contains(where: { $0.name == accent }) { Options.accent = accent }
            if let frost = appearance?.frosting.flatMap(FrostLevel.init) { Options.frost = frost }
        }
        Titles.shared.restore(parts.contains(.titles) ? titles : nil, key: parts.contains(.keys) ? keys?.theMovieDatabase : nil)
        // The library is loaded with this key, so it comes last.
        if parts.contains(.keys), let key = keys?.torBox {
            let isNew = key != model.key
            model.take(key: key)
            if isNew { TV.shared.keyChanged() }
        }
        EventLog.shared.add("Imported \(parts.map(\.rawValue).sorted().joined(separator: ", "))")
        Change.library.post()
        guard hasNewLook else { return }
        let show = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Change.look.post() } }
        if let picture, appearance?.usesWallpaper != false { Wallpaper.use(picture) { _ in show() } } else { show() }
    }
}

/// `Source` is also the name of what `Backup` is made for.
typealias AirTVSource = Source

/// The parts of an imported file that this app has no use for, such as online services. They are in the Keychain, because they can hold keys.
enum Kept {
    static func clear() { Keychain.set(nil as Data?, for: "kept") }
    static func load() -> SettingsBackup? { Keychain.data("kept").flatMap { try? SettingsBackup(file: $0) } }

    static func save(_ given: SettingsBackup, _ parts: Set<BackupPart>) {
        var kept = load() ?? SettingsBackup()
        if parts.contains(.keys) { kept.keys = .init(torBox: nil, theMovieDatabase: nil, traktClientID: given.keys?.traktClientID, twitchClientID: given.keys?.twitchClientID) }
        if parts.contains(.settings) { kept.settings = given.settings }
        if parts.contains(.appearance) { kept.appearance = given.appearance }
        Keychain.set(try? kept.text(), for: "kept")
    }
}

/// Shows what a file has, and takes in what is chosen.
final class ImportPage: FormPage {
    private let backup: SettingsBackup
    private let contents: [BackupContent]
    private var chosen: Set<BackupPart>

    init(_ backup: SettingsBackup) {
        self.backup = backup
        contents = backup.parts
        chosen = Set(contents.map(\.part))
        super.init()
        title = "Import"
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(leave))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Import", style: .done, target: self, action: #selector(restore))
    }

    override func make() -> [Section] {
        [Section(
            title: "In this file", note: "Keys, settings and the accent colour take the place of the ones here. Everything else is added, and nothing is removed.\n\nThe sign-in to Trakt is not in the file, because each device needs its own.",
            rows: contents.map { content in
                Row(title: content.part.title, detail: content.detail, isOn: chosen.contains(content.part)) { [weak self] _ in
                    guard let self else { return }
                    if self.chosen.remove(content.part) == nil { self.chosen.insert(content.part) }
                    self.navigationItem.rightBarButtonItem?.isEnabled = !self.chosen.isEmpty
                    self.update()
                }
            }
        )]
    }

    @objc private func leave() { dismiss(animated: true) }

    @objc private func restore() {
        let (backup, chosen, page) = (backup, chosen, presentingViewController)
        dismiss(animated: true) {
            backup.restore(chosen)
            // The new look replaces the screens a moment later, so this is shown by whatever is there then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                (UIApplication.shared.keyWindow?.rootViewController ?? page)?.tell("Imported", "Your library loads now. Posters appear once every title has been read.")
            }
        }
    }

    // MARK: Choosing a file

    private static var picker: Picker?

    static func pick(on page: UIViewController) {
        let picker = Picker { open($0, on: page) }
        self.picker = picker
        let browser = UIDocumentPickerViewController(documentTypes: [kUTTypeJSON as String, kUTTypeData as String], in: .import)
        browser.delegate = picker
        page.show(browser)
    }

    static func open(_ url: URL, on page: UIViewController) {
        Work.attempt({ () -> SettingsBackup in
            let isGuarded = url.startAccessingSecurityScopedResource()
            defer { if isGuarded { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            // A copy that iOS made for this app holds the keys, so it does not stay.
            if url.path.contains("/Inbox/") || url.path.contains("-Inbox/") { try? FileManager.default.removeItem(at: url) }
            return try SettingsBackup(file: data)
        }) { result in
            switch result {
            case .success(let backup):
                guard !backup.parts.isEmpty else { return page.tell("This file is empty") }
                let navigation = Navigation(rootViewController: ImportPage(backup))
                navigation.modalPresentationStyle = .formSheet
                page.show(navigation)
            case .failure(let error):
                EventLog.shared.add("Import failed: \((error as? BackupProblem).map { "\($0)".prefix(12) } ?? "file")")
                page.tell("This file could not be imported", error.localizedDescription)
            }
        }
    }

    private final class Picker: NSObject, UIDocumentPickerDelegate {
        private let done: (URL) -> Void
        init(_ done: @escaping (URL) -> Void) { self.done = done }
        func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            // The browser closes first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if let url = urls.first { self.done(url) } }
        }
    }
}
