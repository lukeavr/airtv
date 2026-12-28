import SwiftUI

/// The paired TVs in Settings: which one is the main TV, and the one that is connected now.
struct TVSettings: View {
    @Environment(AppModel.self) private var app
    @State private var addsTV = false
    @State private var asksForget = false
    @State private var asksName = false
    @State private var newName = ""
    @State private var sentKey = false
    @State private var asksOpening = false
    @State private var result: String?
    @State private var linksYouTube = false
    @State private var choosesProfile = false
    private let tv = TVModel.shared

    var body: some View {
        CardForm {
            if tv.allPaired.count > 1 { choices }
            if let paired = tv.paired {
                connected(paired)
                if paired.isAppleTV { opening(paired) } else { wakeShortcut }
                if app.settings.youTube { youTube }
            }
            Section { Button(tv.paired == nil ? "Add a TV" : "Add another TV") { addsTV = true } }
        }
        .task { await tv.check() }
        .onChange(of: tv.paired?.id, initial: true) { _ = YouTubeOnTV.shared.useCurrentTV() }
        .onChange(of: tv.paired?.id) { (sentKey, result) = (false, nil) }
        .sheet(isPresented: $addsTV) { AddTVView().sheetLook() }
        .sheet(isPresented: $choosesProfile) {
            NavigationStack {
                CardForm { ProfileChoice { choosesProfile = false } }
                    .navigationTitle("Profile")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosesProfile = false } } }
            }
            .sheetLook()
        }
        .sheet(isPresented: $linksYouTube) { YouTubePairing().sheetLook() }
        .sheet(isPresented: $asksOpening) { OpeningSetup().sheetLook() }
        .alert("Name of the TV", isPresented: $asksName) {
            TextField("Name", text: $newName)
            Button("Save") { tv.rename(newName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var choices: some View {
        Section {
            Picker("Main TV", selection: Binding(get: { tv.main?.id ?? "" }, set: { tv.setMain($0) })) { names }
            Picker("Connected TV", selection: Binding(get: { tv.paired?.id ?? "" }, set: { tv.choose($0) })) { names }
        } footer: {
            Text("This device connects to the main TV by itself, and shares watch history and Continue Watching only with that one. Another TV that you choose stays connected until you have been away from AirTV for an hour.")
        }
        .disabled(tv.step != nil && tv.step != .stayedOff)
    }

    private var names: some View { ForEach(tv.allPaired) { Text($0.name).tag($0.id) } }

    private func connected(_ paired: PairedTV) -> some View {
        Section {
            LabeledContent(tv.name, value: status)
            if paired.profiles != nil {
                Button { choosesProfile = true } label: {
                    LabeledContent("Profile") {
                        HStack(spacing: 10) {
                            if let profile = paired.profile {
                                Text(profile.name)
                                Avatar(profile: profile, size: 28)
                            } else {
                                Text("Choose")
                            }
                        }
                    }
                }
                .disabled(tv.power != .ready || tv.step != nil)
            }
            Button("Rename") {
                newName = tv.name
                asksName = true
            }
            Button(sentKey ? "TorBox key sent" : "Update TorBox key on TV") {
                tv.sendKey()
                sentKey = true
            }
            .disabled(tv.power != .ready || sentKey || tv.needsProfile)
            Button("Forget this TV", role: .destructive) { asksForget = true }
                .confirmationDialog("Forget this TV?", isPresented: $asksForget, titleVisibility: .visible) {
                    Button("Forget this TV", role: .destructive) { tv.forget() }
                } message: {
                    Text("You need a new code to use it again.")
                }
        } header: {
            Text(paired.title)
        } footer: {
            if paired.needsProfile {
                Text("Choose whose device this is. Until then, nothing is shared with \(tv.name).")
            } else if paired.profiles != nil {
                Text("This device shares its library, history and settings with its profile on \(tv.name), and other devices of that profile can control it. To change the profile, open AirTV on the TV first.")
            }
        }
    }

    /// Without this, AirTV has to be opened by hand on the Apple TV before a video can go there.
    private func opening(_ paired: PairedTV) -> some View {
        Section {
            if paired.remoteKey == nil {
                Button("Set up") { asksOpening = true }.disabled(tv.power != .ready)
            } else {
                Button(tv.step == nil ? "Test" : "Waiting for the Apple TV") {
                    result = nil
                    Task { result = await tv.testOpening() ?? "AirTV is open on the Apple TV." }
                }
                .disabled(tv.step != nil)
                if let result { Text(result) }
                Button("Turn off", role: .destructive) { tv.forgetOpening() }
            }
        } header: {
            Text("Switch on and open from here")
        } footer: {
            Text(paired.remoteKey == nil
                 ? "Lets this device switch the Apple TV on, open AirTV there and change the volume. Open AirTV on the Apple TV first. It then shows a code of four digits."
                 : "To test it, put the Apple TV to sleep and tap Test.")
        }
    }

    private var youTube: some View {
        Section {
            if YouTubeOnTV.shared.remote?.isPaired == true {
                Button("Forget the link", role: .destructive) { YouTubeOnTV.shared.remote?.forget() }
            } else {
                Button("Link") { linksYouTube = true }
            }
        } header: {
            Text("YouTube on this TV")
        } footer: {
            Text("Videos from the YouTube page play in YouTube's own app on the TV. The link lets this device pause, skip and change them.")
        }
    }

    private var wakeShortcut: some View {
        @Bindable var settings = app.settings
        return Section {
            TextField("Exact name of your shortcut", text: $settings.wakeShortcut).autocorrectionDisabled()
            Button(tv.step == .waking ? "Waiting for the TV" : "Test") {
                result = nil
                Task { result = await tv.testWaking() ? "The TV is on." : "The TV did not switch on." }
            }
            .disabled(tv.step != nil)
            if let result { Text(result) }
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

    private var status: String {
        switch tv.power {
        case .unknown, .checking: "Checking"
        case .ready: tv.busy.map { "In use by \($0)" } ?? "Ready"
        case .on: "On"
        case .off: tv.isAppleTV && tv.paired?.remoteKey == nil ? "AirTV is not open" : "Off"
        }
    }
}

/// Asks for the code of the Apple TV itself, which is not AirTV's own code.
private struct OpeningSetup: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var showsField = false
    @State private var isBusy = true
    @State private var problem: String?
    @FocusState private var typesCode: Bool
    private let tv = TVModel.shared

    var body: some View {
        NavigationStack {
            CardForm {
                Section {
                    if showsField {
                        TextField("Four digits", text: $code)
                            .keyboardType(.numberPad)
                            .font(.title.monospacedDigit())
                            .focused($typesCode)
                            .onAppear { typesCode = true }
                            .onChange(of: code) {
                                code = String(code.filter(\.isNumber).prefix(4))
                                if code.count == 4 { finish() }
                            }
                    }
                    if isBusy {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(showsField ? "Checking the code" : "Asking \(tv.name) for a code")
                        }
                    } else if !showsField {
                        Button("Try again") { Task { await start() } }
                    }
                } header: {
                    Text("Code on the Apple TV")
                }
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle("Switch on and open")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await start() }
        .onDisappear { tv.cancelOpeningSetup() }
    }

    private func start() async {
        (isBusy, showsField, code) = (true, false, "")
        do {
            try await tv.startOpeningSetup()
            showsField = true
        } catch {
            problem = TVModel.explain(error, tv.name, isPlayingHere: false)
        }
        isBusy = false
    }

    private func finish() {
        guard !isBusy else { return }
        (isBusy, problem) = (true, nil)
        Task {
            do {
                try await tv.finishOpeningSetup(code: code)
                dismiss()
            } catch {
                problem = "The Apple TV did not accept that code. Try again with a new one."
                (showsField, isBusy) = (false, false)
            }
        }
    }
}
