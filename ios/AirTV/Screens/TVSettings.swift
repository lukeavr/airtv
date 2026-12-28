import SwiftUI

/// The paired TV and its wake shortcut, in Settings.
struct TVSettings: View {
    @Environment(AppModel.self) private var app
    @State private var addsTV = false
    @State private var asksForget = false
    @State private var asksName = false
    @State private var newName = ""
    @State private var sentKey = false
    @State private var wakeResult: String?
    private let tv = TVModel.shared

    var body: some View {
        @Bindable var settings = app.settings
        Section {
            if tv.paired != nil {
                LabeledContent(tv.name, value: status)
                Button("Rename") {
                    newName = tv.name
                    asksName = true
                }
                Button(sentKey ? "TorBox key sent" : "Update TorBox key on TV") {
                    tv.sendKey()
                    sentKey = true
                }
                .disabled(tv.power != .ready || sentKey)
                Button("Forget this TV", role: .destructive) { asksForget = true }
                    .confirmationDialog("Forget this TV?", isPresented: $asksForget, titleVisibility: .visible) {
                        Button("Forget this TV", role: .destructive) { tv.forget() }
                    } message: {
                        Text("You need a new code to use it again.")
                    }
            } else {
                Button("Add a TV") { addsTV = true }
            }
        }
        .task { await tv.check() }
        .sheet(isPresented: $addsTV) { AddTVView().sheetLook() }
        .alert("Name of the TV", isPresented: $asksName) {
            TextField("Name", text: $newName)
            Button("Save") { tv.rename(newName) }
            Button("Cancel", role: .cancel) {}
        }
        if tv.paired != nil {
            Section {
                TextField("Exact name of your shortcut", text: $settings.wakeShortcut).autocorrectionDisabled()
                Button(tv.step == .waking ? "Waiting for the TV" : "Test") {
                    wakeResult = nil
                    Task { wakeResult = await tv.testWaking() ? "The TV is on." : "The TV did not switch on." }
                }
                .disabled(tv.step != nil)
                if let wakeResult { Text(wakeResult) }
            } header: {
                Text("Wake shortcut")
            } footer: {
                Text("""
                1. In Shortcuts, create an automation for a notification from AirTV with “\(WakeNotification.title)” in its title.
                2. Let it run your MagicPacket shortcut, without asking first.
                3. Type the shortcut's name above. It is only used if the automation does not run.
                4. Switch the TV off and tap Test.
                """)
            }
        }
    }

    private var status: String {
        switch tv.power {
        case .unknown, .checking: "Checking"
        case .ready: "Ready"
        case .on: "On"
        case .off: "Off"
        }
    }
}
