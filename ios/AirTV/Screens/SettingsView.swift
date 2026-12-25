import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var changesKey = false
    @State private var asksRemove = false
    @State private var asksClear = false

    private static let languages = ["en", "af", "ar", "zh", "da", "nl", "fi", "fr", "de", "el", "he", "hi", "it", "ja", "ko", "no", "pl", "pt", "ru", "es", "sv", "tr", "xh", "zu"]
        .map { (code: $0, name: TrackChoice.name(of: $0) ?? $0) }
        .sorted { $0.name < $1.name }

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                Section("TorBox") {
                    LabeledContent("Key", value: "Ends in \(app.key.suffix(4))")
                    Button("Change") { changesKey = true }
                    Button("Remove", role: .destructive) { asksRemove = true }
                }
                Section("Playing") {
                    Picker("Audio language", selection: $settings.audioLanguage) { languages }
                    Picker("Subtitle language", selection: $settings.subtitleLanguage) {
                        Text("Off").tag("")
                        languages
                    }
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Picker("Mobile data", selection: $settings.mobileData) {
                            ForEach(Settings.MobileData.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
                TVSettings()
                Section("Library") {
                    Toggle("Show hidden files", isOn: $settings.showHidden)
                        .onChange(of: settings.showHidden) { Task { await app.rebuild() } }
                }
                Section {
                    ShareLink("Share a problem report", item: EventLog.shared.report)
                    Button("Clear saved data", role: .destructive) { asksClear = true }
                } footer: {
                    Text("A problem report has no titles, file names, links, keys or network addresses.")
                }
                Section("About") {
                    LabeledContent("AirTV", value: "\(EventLog.App.version) (\(EventLog.App.build))")
                    LabeledContent("MPVKit", value: "1.1.1-av1")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .navigationDestination(isPresented: $changesKey) {
                ScrollView { KeyForm(button: "Save") { changesKey = false }.padding(24) }
                    .navigationTitle("TorBox key")
                    .background(Color(.systemGroupedBackground))
            }
            .confirmationDialog("Remove the TorBox key?", isPresented: $asksRemove, titleVisibility: .visible) {
                Button("Remove key", role: .destructive) {
                    dismiss()
                    app.removeKey()
                }
            } message: {
                Text("Your watch positions stay on this device.")
            }
            .confirmationDialog("Clear all saved data?", isPresented: $asksClear, titleVisibility: .visible) {
                Button("Clear saved data", role: .destructive) {
                    dismiss()
                    app.clearSavedData()
                }
            } message: {
                Text("This removes your key, the paired TV, watch positions and settings from this device. Files in TorBox are not changed.")
            }
        }
    }

    private var languages: some View {
        ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
    }
}
