import UIKit

/// A list made of rows that are described in code.
class FormPage: ListPage {
    struct Row {
        var title: String
        var detail = ""
        var isOn: Bool?
        var isLink = false
        var isDestructive = false
        var isButton = false
        var action: (UIView) -> Void = { _ in }
    }

    struct Section {
        var title: String?
        var note: String?
        var rows: [Row]
    }

    private(set) var sections: [Section] = []

    /// Made again after every change.
    func make() -> [Section] { [] }

    func update() {
        sections = make()
        tableView.reloadData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        update()
    }

    override func numberOfSections(in view: UITableView) -> Int { sections.count }
    override func tableView(_ view: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ view: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].title }
    override func tableView(_ view: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].note }

    override func tableView(_ view: UITableView, cellForRowAt index: IndexPath) -> UITableViewCell {
        let (cell, item) = (row(index), sections[index.section].rows[index.row])
        cell.show(item.title, item.detail)
        cell.title.textColor = item.isDestructive ? UIColor(red: 1, green: 0.3, blue: 0.27, alpha: 1) : item.isButton ? Theme.accent : Theme.text
        cell.accessoryType = item.isLink ? .disclosureIndicator : .none
        if let isOn = item.isOn {
            let toggle = UISwitch()
            (toggle.isOn, toggle.onTintColor, toggle.isUserInteractionEnabled) = (isOn, Theme.accent, false)
            cell.accessoryView = toggle
        } else { cell.accessoryView = nil }
        return cell
    }

    override func tableView(_ view: UITableView, didSelectRowAt index: IndexPath) {
        view.deselectRow(at: index, animated: true)
        sections[index.section].rows[index.row].action(view.cellForRow(at: index) ?? view)
    }

    func open(_ page: UIViewController) { navigationController?.pushViewController(page, animated: true) }
}

final class SettingsPage: FormPage {
    private var listener: Listener?

    override func viewDidLoad() {
        super.viewDidLoad()
        listener = Listener([.library, .titles, .tv, .addons, .trakt]) { [weak self] in
            guard let self, self.presentedViewController == nil, self.view.window != nil else { return }
            self.update()
        }
    }

    override func make() -> [Section] {
        let (model, titles, tv) = (Model.shared, Titles.shared, TV.shared)
        let power: String
        switch tv.power {
        case .ready: power = tv.needsProfile ? "Choose your profile" : "Connected"
        case .checking: power = "Looking for it"
        case .on: power = "On, AirTV is not open there"
        case .off: power = "Off, or not on this network"
        case .unknown: power = ""
        }
        func language(_ code: String) -> String { code.isEmpty ? "Off" : TrackChoice.name(of: code) ?? code }
        return [
            Section(title: "Keys", note: "Import takes the keys, watch history, matched titles and settings from a file that AirTV on another iPad or iPhone exported.", rows: [
                Row(title: "TorBox", detail: model.key.isEmpty ? "Add your key" : "Key saved", isLink: true) { [weak self] _ in self?.torBox() },
                Row(title: "The Movie Database", detail: titles.key.isEmpty ? "Add a free key for posters and descriptions" : titles.problem ?? "Key saved", isLink: true) { [weak self] _ in self?.movieDatabase() },
                Row(title: "Import", isLink: true) { [weak self] _ in if let self { ImportPage.pick(on: self) } },
                Row(title: "Export", isLink: true) { [weak self] in self?.export($0) },
            ]),
            Section(title: "Services", note: nil, rows: [
                Row(title: "Stremio addons", detail: Addons.shared.all.isEmpty ? "Play what is not in your library" : Addons.shared.all.count == 1 ? "1 addon" : "\(Addons.shared.all.count) addons", isLink: true) { [weak self] _ in self?.open(AddonsPage()) },
                Row(title: "Trakt", detail: TraktAccount.shared.isSignedIn ? (TraktAccount.shared.name.isEmpty ? "Signed in" : TraktAccount.shared.name) : "Not signed in", isLink: true) { [weak self] _ in self?.open(TraktPage()) },
            ]),
            Section(title: "TV", note: nil, rows: tv.all.enumerated().map { place, one in
                Row(title: one.name, detail: [one.title, one.profile?.name, place == 0 ? power : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  "), isLink: true) { [weak self] _ in self?.open(TVPage(one.id)) }
            } + [Row(title: "Add a TV", isButton: true) { [weak self] _ in self?.open(PairPage()) }]),
            Section(title: "Languages", note: "A track that you choose while watching is remembered for the other videos in its folder.", rows: [
                Row(title: "Sound", detail: language(Options.audioLanguage), isLink: true) { [weak self] in self?.chooseLanguage($0, isSound: true) },
                Row(title: "Subtitles", detail: language(Options.subtitleLanguage), isLink: true) { [weak self] in self?.chooseLanguage($0, isSound: false) },
            ]),
            Section(title: "Appearance", note: nil, rows: [
                Row(title: "Dark", isOn: Options.isDark) { _ in
                    Options.isDark.toggle()
                    Change.look.post()
                },
                Row(title: "Accent colour", detail: Options.accent.capitalized, isLink: true) { [weak self] source in
                    self?.choose("Accent colour", from: source, Theme.accents.map { accent in
                        Choice(title: accent.name.capitalized, isChosen: accent.name == Options.accent) {
                            Options.accent = accent.name
                            Change.look.post()
                        }
                    })
                },
                Row(title: "Wallpaper", detail: Wallpaper.isOn ? "On" : "Off", isLink: true) { [weak self] in self?.chooseWallpaper($0) },
            ] + frosting),
            Section(title: "Library", note: nil, rows: [
                Row(title: "Show samples and hidden files", isOn: Options.showHidden) { [weak self] _ in
                    Options.showHidden.toggle()
                    Model.shared.rebuild()
                    TV.shared.sendChoices()
                    self?.update()
                },
            ]),
            Section(title: "About", note: "AirTV \(Device.version)", rows: [
                Row(title: "Share problem report", detail: "It never holds titles, file names, links, keys or addresses", isButton: true) { [weak self] in
                    self?.share([EventLog.shared.report], from: $0)
                },
                Row(title: "Clear everything on this iPad", isDestructive: true) { [weak self] in
                    self?.choose("Clear everything?", "Your keys, watch history and TVs are removed from this iPad. Nothing changes in TorBox.", from: $0, [Choice(title: "Clear everything", isDestructive: true) {
                        TV.shared.forgetAll()
                        TV.shared.mac = ""
                        Titles.shared.clear()
                        Model.shared.clear()
                        Addons.shared.clear()
                        TraktAccount.shared.clear()
                        OnlineSubtitles.clear()
                        Wallpaper.remove()
                        Kept.clear()
                        Pictures.clear()
                        Options.reset()
                        Change.look.post()
                    }])
                },
            ]),
        ]
    }

    private var frosting: [Row] {
        guard Wallpaper.isOn else { return [] }
        return [Row(title: "Frosting", detail: Options.frost.rawValue.capitalized, isLink: true) { [weak self] source in
            self?.choose("Frosting", from: source, FrostLevel.allCases.map { level in
                Choice(title: level.rawValue.capitalized, isChosen: level == Options.frost) {
                    Options.frost = level
                    Wallpaper.frostAgain { Change.look.post() }
                }
            })
        }]
    }

    private func chooseWallpaper(_ source: UIView) {
        guard Wallpaper.isOn else { return Wallpaper.pick(on: self, from: source) }
        choose("Wallpaper", from: source, [Choice(title: "Choose another picture") { Wallpaper.pick(on: self, from: source) }, Choice(title: "Remove the wallpaper", isDestructive: true) {
            Wallpaper.remove()
            Change.look.post()
        }])
    }

    private func torBox() {
        ask("TorBox", "Paste your API key. You find it on torbox.app, in Settings.", placeholder: "Key", button: "Save") { text in
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            Model.shared.useKey(text) { if let error = $0 { self.tell("That did not work", error.localizedDescription) } else { self.update() } }
        }
    }

    private func movieDatabase() {
        ask("The Movie Database", "Paste your API key. A free one comes with an account at themoviedb.org.", placeholder: "Key", button: "Save") { text in
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            Titles.shared.useKey(text) { if let error = $0 { self.tell("That did not work", error.localizedDescription) } else { self.update() } }
        }
    }

    private func chooseLanguage(_ source: UIView, isSound: Bool) {
        let now = isSound ? Options.audioLanguage : Options.subtitleLanguage
        var all = Options.languages
        if !now.isEmpty, !all.contains(now) { all.insert(now, at: 0) }
        choose(isSound ? "Sound" : "Subtitles", from: source, (isSound ? [] : [""]).map { code in Choice(title: "Off", isChosen: now == code) { self.use(code, isSound) } } + all.map { code in
            Choice(title: TrackChoice.name(of: code) ?? code, isChosen: now == code) { self.use(code, isSound) }
        })
    }

    private func use(_ code: String, _ isSound: Bool) {
        if isSound { Options.audioLanguage = code } else { Options.subtitleLanguage = code }
        TV.shared.sendChoices()
        update()
    }

    private func export(_ source: UIView) {
        choose("Export", "The file holds your keys as they are. Keep it private.", from: source, [Choice(title: "Export settings and history") {
            do {
                let place = FileManager.default.temporaryDirectory.appendingPathComponent("AirTV settings \(Old.text(Date()).prefix(10)).json")
                try SettingsBackup.here().text().write(to: place, options: .completeFileProtection)
                self.share([place], from: source)
            } catch { self.tell("The file could not be made", error.localizedDescription) }
        }])
    }

    private func share(_ items: [Any], from source: UIView) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = source
        sheet.popoverPresentationController?.sourceRect = source.bounds
        show(sheet)
    }
}

/// One paired TV.
final class TVPage: FormPage {
    private let id: String
    private var listener: Listener?
    private var one: PairedTV? { TV.shared.all.first { $0.id == id } }
    private var isUsed: Bool { TV.shared.paired?.id == id }

    init(_ id: String) {
        self.id = id
        super.init()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = one?.name
        navigationItem.largeTitleDisplayMode = .never
        listener = Listener([.tv]) { [weak self] in if self?.presentedViewController == nil { self?.update() } }
    }

    override func make() -> [Section] {
        guard let one else { return [] }
        var sections: [Section] = []
        if !isUsed { sections.append(Section(title: nil, note: "Watch history is kept in step with the TV in use.", rows: [Row(title: "Use this TV", isButton: true) { [weak self] _ in if let self { TV.shared.use(self.id) } }])) }
        if isUsed, let profiles = one.profiles {
            sections.append(Section(title: "Who are you?", note: one.needsProfile ? "Nothing is shared with the TV until you choose." : "Everyone has their own watch history.", rows: profiles.map { profile in
                Row(title: (profile.id == one.profile?.id ? "✓ " : "") + profile.name) { [weak self] _ in if profile.id != one.profile?.id { self?.use(profile.id, nil) } }
            } + (profiles.count < Profile.most ? [Row(title: "New profile", isButton: true) { [weak self] _ in
                self?.ask("New profile", nil, placeholder: "Name", button: "Add") { name in
                    let name = Profile.clean(name)
                    if !name.isEmpty { self?.use(nil, name) }
                }
            }] : [])))
        }
        if isUsed, !one.isAppleTV {
            sections.append(Section(
                title: "Switching it on", note: "This iPad wakes the TV by its network address, which the TV shows in its network settings as MAC address. It is kept on this iPad only.",
                rows: [Row(title: "Network address", detail: TV.shared.mac.isEmpty ? "Not set" : "Saved", isLink: true) { [weak self] _ in
                    self?.ask("Network address", "Twelve letters and digits, with or without colons.", placeholder: "MAC address", text: TV.shared.mac, button: "Save") { text in
                        guard text.isEmpty || Wake.bytes(text) != nil else { self?.tell("That is not a network address", "It has twelve digits and letters from A to F."); return }
                        TV.shared.mac = text
                        self?.update()
                    }
                }]
            ))
        }
        sections.append(Section(title: nil, note: nil, rows: [Row(title: "Forget this TV", isDestructive: true) { [weak self] source in
            guard let self else { return }
            self.choose("Forget \(one.name)?", nil, from: source, [Choice(title: "Forget this TV", isDestructive: true) {
                TV.shared.forget(self.id)
                self.navigationController?.popViewController(animated: true)
            }])
        }]))
        return sections
    }

    private func use(_ id: String?, _ name: String?) {
        TV.shared.chooseProfile(id: id, name: name) { if let error = $0 { self.tell("That did not work", TV.shared.explain(error)) } else { self.update() } }
    }
}

/// Finds TVs on the network and pairs with one.
final class PairPage: FormPage {
    private let finder = TVFinder()
    private var found: [TVFinder.Found] = []
    private var status = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Add a TV"
        navigationItem.largeTitleDisplayMode = .never
        finder.start { [weak self] new in
            guard let self, !self.found.contains(where: { $0.name == new.name }) else { return }
            self.found.append(new)
            self.update()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isMovingFromParent else { return }
        finder.stop()
        TV.shared.cancelPairing()
    }

    override func make() -> [Section] {
        [
            Section(title: "On this network", note: found.isEmpty ? "Open AirTV on the TV. It then appears here." : nil, rows: found.map { one in
                Row(title: one.name, detail: one.kind == PairedTV.appleTV ? "Apple TV" : "LG TV", isLink: true) { [weak self] _ in self?.pair(one.host, one.port, one.kind) }
            }),
            Section(title: nil, note: status.isEmpty ? nil : status, rows: [Row(title: "Enter an address", detail: "For an LG TV that does not appear", isButton: true) { [weak self] _ in
                self?.ask("Address of the TV", "Such as the IP address in its network settings.", placeholder: "Address", button: "Connect") { text in
                    let host = text.trimmingCharacters(in: .whitespaces)
                    if !host.isEmpty { self?.pair(host, nil, nil) }
                }
            }]),
        ]
    }

    private func say(_ text: String) {
        status = text
        update()
    }

    private func pair(_ host: String, _ port: Int?, _ kind: String?) {
        say(kind == PairedTV.appleTV ? "Connecting" : "Connecting. If the TV asks for permission, choose Accept there.")
        TV.shared.startPairing(host: host, port: port, kind: kind) { [weak self] error in
            guard let self else { return }
            if let error { return self.say(error is CancellationError ? "" : TV.shared.explain(error)) }
            self.say("The TV shows a code.")
            self.enterCode(host, port, kind)
        }
    }

    private func enterCode(_ host: String, _ port: Int?, _ kind: String?, _ problem: String? = nil) {
        ask("Code on the TV", problem, placeholder: "Six digits", isNumber: true, button: "Pair") { code in
            TV.shared.finishPairing(code: code.filter(\.isNumber), host: host, port: port, kind: kind) { error in
                if case LinkError.refused("wrongCode")? = error { return self.enterCode(host, port, kind, "That code is not right.") }
                if let error { return self.say(TV.shared.explain(error)) }
                guard let navigation = self.navigationController, let tv = TV.shared.paired else { return }
                navigation.popToRootViewController(animated: false)
                navigation.pushViewController(TVPage(tv.id), animated: true)
            }
        }
    }
}
