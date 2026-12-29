import UIKit

/// The Stremio addons.
final class AddonsPage: FormPage {
    private var listener: Listener?
    private var checking: Set<String> = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Stremio addons"
        navigationItem.largeTitleDisplayMode = .never
        listener = Listener([.addons]) { [weak self] in self?.update() }
    }

    override func make() -> [Section] {
        let addons = Addons.shared
        return [
            Section(title: "Your addons", note: "The TV and the devices linked to your profile on it have the same addons. Adding or removing one here does the same there.", rows: addons.all.map { addon in
                Row(title: addon.name.isEmpty ? "Stremio addon" : addon.name, detail: checking.contains(addon.address) ? "Checking" : addons.problems[addon.address] ?? URL(string: addon.address)?.host ?? "", isLink: true) { [weak self] source in
                    self?.choose(addon.name, from: source, [
                        Choice(title: "Test") { self?.test(addon.address) }, Choice(title: "Remove", isDestructive: true) { addons.remove(addon.address) },
                    ])
                }
            } + [Row(title: "Add an addon", isButton: true) { [weak self] _ in self?.add("") }]),
            Section(title: nil, note: "The address is the one that an addon's Install button gives, such as Torrentio's. It is kept in this iPad's Keychain and never written to the log.", rows: []),
        ]
    }

    private func test(_ address: String) {
        checking.insert(address)
        update()
        Addons.shared.test(address) { [weak self] problem in
            self?.checking.remove(address)
            self?.update()
            self?.tell(problem == nil ? "The addon works" : "That did not work", problem)
        }
    }

    private func add(_ text: String) {
        ask("Add an addon", "Paste the address of a Stremio stream addon.", placeholder: "Address", text: text, button: "Add") { text in
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            Addons.shared.add(text) { error in if let error { self.tell("That did not work", (error as? StremioError)?.localizedDescription ?? "This addon is not responding.") } }
        }
    }
}

/// The Trakt account.
final class TraktPage: FormPage {
    private var listener: Listener?
    private var isAsking = false
    private var trakt: TraktAccount { .shared }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Trakt"
        navigationItem.largeTitleDisplayMode = .never
        listener = Listener([.trakt, .tv]) { [weak self] in if self?.presentedViewController == nil { self?.update() } }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent { trakt.cancelSignIn() }
    }

    override func make() -> [Section] {
        if let code = trakt.code {
            return [Section(title: "Enter this code on Trakt's site, then come back here", note: "\(code.address.absoluteString)\n\nWaiting for Trakt", rows: [
                Row(title: code.user),
                Row(title: "Copy the code and open Trakt", isButton: true) { _ in
                    UIPasteboard.general.string = code.user
                    UIApplication.shared.open(code.address)
                },
                Row(title: "Cancel", isDestructive: true) { [weak self] _ in
                    self?.trakt.cancelSignIn()
                    self?.isAsking = false
                    self?.update()
                },
            ])]
        }
        let about = "Keeps your watch history and the places where you stopped in step with Trakt. Your files and links are never sent."
        guard trakt.isSignedIn else {
            return [Section(title: nil, note: [trakt.problem, about].compactMap { $0 }.joined(separator: "\n\n"), rows: [
                Row(title: isAsking ? "Asking Trakt" : "Sign in", detail: trakt.clientID.isEmpty ? "Needs a Client ID from Trakt's site" : "", isButton: true) { [weak self] _ in self?.signIn() },
                Row(title: trakt.clientID.isEmpty ? "Create a Client ID" : "Change the Client ID", detail: "The redirect URI is \(TraktClient.redirect)", isLink: true) { [weak self] _ in self?.changeID() },
            ])]
        }
        var sections = [Section(title: "Account", note: [trakt.problem, about].compactMap { $0 }.joined(separator: "\n\n"), rows: [
            Row(title: trakt.name.isEmpty ? "Signed in" : trakt.name, detail: trakt.isSyncing ? "Syncing" : trakt.synced.map { "Last synced \(DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short))" } ?? "Not synced yet"),
            Row(title: "Sync now", isButton: true) { [weak self] _ in self?.trakt.sync(after: 0) },
        ])]
        if let tv = TV.shared.paired, let isIn = tv.trakt {
            sections.append(Section(title: tv.name, note: "The TV then tells Trakt by itself what you watch on it, also while this iPad is off. It needs its own approval, with the same account.", rows: [
                Row(title: isAsking ? "Asking Trakt" : isIn ? "Sign the TV out" : "Sign the TV in", detail: TV.shared.power == .ready ? "" : "Open AirTV on the TV first", isButton: true) { [weak self] _ in
                    guard TV.shared.power == .ready else { return }
                    if isIn { TV.shared.setTrakt(nil, clientID: "") } else { self?.start { TraktAccount.shared.signInTV(done: $0) } }
                },
            ]))
        }
        sections.append(Section(title: nil, note: nil, rows: [Row(title: "Sign out", isDestructive: true) { [weak self] source in
            self?.choose("Sign out of Trakt?", nil, from: source, [Choice(title: "Sign out", isDestructive: true) { self?.trakt.signOut() }])
        }]))
        return sections
    }

    private func signIn() {
        guard !trakt.clientID.isEmpty else { return changeID() }
        start { TraktAccount.shared.signIn(TraktAccount.shared.clientID, done: $0) }
    }

    private func start(_ work: (@escaping (Error?) -> Void) -> Void) {
        guard !isAsking else { return }
        isAsking = true
        update()
        work { [weak self] error in
            self?.isAsking = false
            self?.update()
            if let error { self?.tell("That did not work", error.localizedDescription) }
        }
    }

    private func changeID() {
        choose("Client ID", "Trakt needs an app entry of your own. Create one called AirTV on Trakt's site, with \(TraktClient.redirect) as the redirect URI. One Client ID works for all your devices.", from: nil, [
            Choice(title: "Create the entry on Trakt's site") { UIApplication.shared.open(URL(string: "https://app.trakt.tv/settings/apps/api/new")!) },
            Choice(title: "Enter the Client ID") {
                self.ask("Client ID", nil, placeholder: "Client ID", text: self.trakt.clientID, button: "Sign in") { text in
                    guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    self.start { TraktAccount.shared.signIn(text, done: $0) }
                }
            },
        ])
    }
}
