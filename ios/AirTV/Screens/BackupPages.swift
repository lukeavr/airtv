import SwiftUI
import UniformTypeIdentifiers

/// Settings, Export and import.
struct BackupPage: View {
    @State private var anchor = ShareAnchor()
    @State private var asksExport = false
    @State private var failed = false
    @State private var imports = false

    var body: some View {
        CardForm {
            Section {
                Button("Export settings", systemImage: "square.and.arrow.up") { asksExport = true }
                    .background { ShareAnchorView(anchor: anchor).accessibilityHidden(true) }
                    .confirmationDialog("Export your settings with your keys?", isPresented: $asksExport, titleVisibility: .visible) {
                        Button("Export") { export() }
                    } message: {
                        Text("The file is plain text and has your TorBox key, your other keys and your addon addresses. Anyone who has it can use your accounts, so keep it private.")
                    }
                    .alert("The settings could not be exported", isPresented: $failed) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text("Try again. If it keeps happening, close AirTV and open it once more.")
                    }
            } footer: {
                Text("One file with your keys, addons, local library, Continue Watching, watched marks, matched titles, settings and wallpaper. You can open it in a text editor, for example to change a key, and import it afterwards.")
            }
            Section {
                Button("Import settings", systemImage: "square.and.arrow.down") { imports = true }
            } footer: {
                Text("You choose what to import. Addons, titles and history are added to what is here. Keys, settings and the appearance replace the ones here. Your linked TV gets them too. The sign-in to Trakt and the link with a TV are not in the file, because each device needs its own.")
            }
        }
        .importsSettings(isPresented: $imports)
        .onDisappear(perform: removeFile)
    }

    private var file: URL {
        URL.temporaryDirectory.appending(path: "AirTV settings \(Date.now.formatted(.iso8601.year().month().day())).json")
    }

    /// The copy with the keys does not stay behind.
    private func removeFile() { try? FileManager.default.removeItem(at: file) }

    private func export() {
        do {
            let file = file
            try Homes.shared.current.backup().text().write(to: file, options: [.atomic, .completeFileProtection])
            try anchor.share(file) { removeFile() }
            EventLog.shared.add("Settings: exported")
        } catch {
            removeFile()
            failed = true
        }
    }
}

extension View {
    /// Asks for a file with settings, and shows what is in it before anything changes.
    func importsSettings(isPresented: Binding<Bool>) -> some View { modifier(SettingsImport(isPresented: isPresented)) }
}

private struct SettingsImport: ViewModifier {
    private struct Opened: Identifiable {
        let id = UUID()
        var backup: SettingsBackup
    }

    @Binding var isPresented: Bool
    @State private var opened: Opened?
    @State private var problem: String?

    /// More than any wallpaper and library need.
    private static let mostBytes = 100_000_000

    func body(content: Content) -> some View {
        content
            // An editor can give the file another type, so every file can be chosen.
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.data]) { result in
                do {
                    opened = Opened(backup: try read(try result.get()))
                } catch {
                    problem = (error as? BackupProblem)?.localizedDescription ?? "This file can\u{2019}t be opened."
                    EventLog.shared.add("Settings: a file could not be read")
                }
            }
            .alert("The settings could not be imported", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(item: $opened) { ImportView(backup: $0.backup).sheetLook() }
    }

    private func read(_ file: URL) throws -> SettingsBackup {
        // A file from the Files app can only be read in between these two.
        let isOpen = file.startAccessingSecurityScopedResource()
        defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
        if let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.mostBytes { throw BackupProblem.notAirTV }
        return try SettingsBackup(file: Data(contentsOf: file))
    }
}

/// What a file has, with a switch for each part, and then what is left to do.
private struct ImportView: View {
    private enum Step { case choosing, importing, done }

    var backup: SettingsBackup
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<BackupPart>
    @State private var step = Step.choosing
    @State private var problems: [String] = []

    init(backup: SettingsBackup) {
        self.backup = backup
        _chosen = State(initialValue: Set(backup.parts.map(\.part)))
    }

    var body: some View {
        NavigationStack {
            CardForm {
                if step == .done { result } else { choices }
            }
            .navigationTitle(step == .done ? "Settings imported" : "Import settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if step == .choosing { Button("Cancel") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    switch step {
                    case .choosing: Button("Import", action: start).disabled(chosen.isEmpty)
                    case .importing: ProgressView()
                    case .done: Button("Done") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(step == .importing)
        .onDisappear {
            // The first screen goes away as soon as there is a key, and would take this page with it.
            guard step == .done, chosen.contains(.keys) else { return }
            Task { await Homes.shared.current.restoreKey(backup) }
        }
    }

    @ViewBuilder private var choices: some View {
        Section {
            if backup.parts.isEmpty { Text("This file has nothing to import.").foregroundStyle(.secondary) }
            ForEach(backup.parts) { content in
                let part = content.part
                Toggle(isOn: Binding(get: { chosen.contains(part) }, set: { if $0 { chosen.insert(part) } else { chosen.remove(part) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(part.title)
                        Text(content.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(step == .importing)
        } footer: {
            Text("Keys, settings and the appearance replace the ones on this device. Everything else is added, and nothing is removed.")
        }
    }

    @ViewBuilder private var result: some View {
        if !problems.isEmpty {
            Section { ForEach(problems, id: \.self) { Text($0).foregroundStyle(.red) } }
        }
        Section {
            Label("Your settings are on this device.", systemImage: "checkmark.circle")
            if !TraktStore.shared.clientID.isEmpty, !TraktStore.shared.isSignedIn {
                Label("Sign in to Trakt in Settings, Trakt. The Client ID is filled in already.", systemImage: "arrow.right.circle")
            }
            if TVModel.shared.main == nil {
                Label("Link this device to your TV in Settings, TV.", systemImage: "arrow.right.circle")
            }
        }
    }

    private func start() {
        step = .importing
        Task {
            problems = await Homes.shared.current.restore(backup, chosen)
            EventLog.shared.add("Settings: imported \(chosen.map(\.rawValue).sorted().joined(separator: ", "))")
            step = .done
        }
    }
}
