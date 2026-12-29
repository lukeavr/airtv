import SwiftUI

/// What belongs to the profile on the screen, and can be changed on the TV itself. The LG TV has the same page.
struct SettingsScreen: View {
    @Environment(TVNavigation.self) private var navigation
    /// The device to unlink, once that has been confirmed.
    @State private var leaving: TVModel.LinkedDevice?
    private let hub = TVModel.shared
    private let stremio = StremioStore.shared

    var body: some View {
        let devices = hub.linkedDevices(of: hub.activeProfile)
        let profile = hub.active?.name ?? ""
        let tv = Homes.shared.current.tv
        TitledPage(title: "Settings", detail: hub.name, spacing: 24, showsProfile: true) {
            SettingLine(name: "Profiles", detail: "\(profile) is watching") { Button("Open") { navigation.people = .list } }
            SettingLine(name: "Library", detail: "Which titles this TV shows") { SourceMenu() }
            SettingLine(name: "Stremio addons", detail: stremio.addons.isEmpty ? "None added" : "\(stremio.addons.count) added, shared with your iPhones and iPads") {
                Button("Open") { navigation.open(.addons) }
            }
            if tv.showsTwitch {
                SettingLine(name: "Twitch", detail: tv.twitch.opens == .app ? "Its button opens the Twitch app" : "Its button shows live channels in AirTV") {
                    Button("Open") { navigation.open(.twitchSettings) }
                }
            }
            if CrashNote.last != nil {
                SettingLine(name: "Last crash", detail: "AirTV closed by itself. A photo of this page shows where.") { Button("Open") { navigation.open(.crash) } }
            }
            Text("Linked iPhones and iPads").font(.system(size: 39, weight: .semibold)).padding(.top, 24).accessibilityAddTraits(.isHeader)
            ForEach(devices) { device in
                SettingLine(name: device.name, detail: profile) { Button("Unlink") { leaving = device } }
            }
            if devices.isEmpty {
                Text("None. Open AirTV on your iPhone or iPad, go to Settings, TV, and add this TV.").font(.system(size: 32)).foregroundStyle(Color.quiet)
            }
        }
        .pageLook()
        .alert("Unlink \(leaving?.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { device in
            Button("Unlink", role: .destructive) { hub.unlink(device) }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            if devices.count == 1 {
                Text("No other device is linked to \(profile). Its library, addons and sign-ins are removed from this TV. Nothing changes on \(device.name), in TorBox or on Trakt.")
            } else {
                Text("Nothing changes on \(device.name). To use it with this TV again, forget the TV there, then add it again.")
            }
        }
    }
}

/// A setting with what it is now, and the button that changes it.
private struct SettingLine<Action: View>: View {
    var name: String
    var detail: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 21) {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.system(size: 38, weight: .semibold))
                Text(detail).font(.system(size: 28)).foregroundStyle(Color.quiet)
            }
            .lineLimit(1)
            Spacer()
            action
        }
        .buttonStyle(PillButton(height: 72))
        .padding(.horizontal, 30)
        .padding(.vertical, 21)
        .background(Color.card, in: .rect(cornerRadius: 36))
        .focusSection()
    }
}

/// Live channels play in AirTV itself. Twitch's own pages are only on the iPad and iPhone, because a TV app cannot show a website.
struct TwitchScreen: View {
    @Environment(TVNavigation.self) private var navigation
    @State private var name = ""
    private let tv = Homes.shared.current.tv

    var body: some View {
        let twitch = tv.twitch
        let live = twitch.live ?? []
        TitledPage(title: "Twitch", spacing: 36, showsProfile: true) {
            VStack(alignment: .leading, spacing: 24) {
                heading("Live channels you follow")
                if twitch.name == nil {
                    note("Sign in to see which channels you follow are live.")
                    Button("Twitch settings") { navigation.open(.twitchSettings) }
                } else if let problem = twitch.problem {
                    note(problem)
                } else if twitch.live == nil {
                    note("Loading")
                } else if live.isEmpty {
                    note("None of the channels you follow is live.")
                }
                if !live.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(Measure.still.width), spacing: Measure.gap, alignment: .top), count: 4), alignment: .leading, spacing: 36) {
                        ForEach(live) { LiveCard(live: $0) }
                    }
                }
            }
            .focusSection()
            if !tv.channels.isEmpty {
                VStack(alignment: .leading, spacing: 24) {
                    heading("Watched on this TV")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 24, alignment: .leading)], alignment: .leading, spacing: 24) {
                        ForEach(tv.channels, id: \.self) { channel in Button(channel) { watch(channel) } }
                    }
                }
                .focusSection()
            }
            VStack(alignment: .leading, spacing: 24) {
                heading("Another channel")
                HStack(spacing: 21) {
                    TextField("Name of a channel", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never).onSubmit { watch(name) }
                        .frame(maxWidth: 1200)
                    Button("Watch live") { watch(name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .focusSection()
        }
        .buttonStyle(PillButton())
        .pageLook()
        // Again each minute while the page is open, and after coming back to it.
        .task(id: twitch.name) {
            while !Task.isCancelled {
                await twitch.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func heading(_ text: String) -> some View { Text(text).font(.system(size: 39, weight: .semibold)).accessibilityAddTraits(.isHeader) }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 32)).foregroundStyle(Color.quiet) }

    private func watch(_ text: String) {
        guard let channel = TwitchChannel(text) else { return navigation.say("That is not the name of a channel.") }
        TVPlayback.shared.open(channel)
    }
}

private struct LiveCard: View {
    var live: TwitchLive

    var body: some View {
        Button { TVPlayback.shared.open(live.channel) } label: {
            VStack(alignment: .leading, spacing: 0) {
                CardPicture(url: live.picture, size: Measure.still) { NameTile(name: live.name) }
                CardWords(name: live.name, detail: live.detail, lines: 1)
                Text(live.title).font(.system(size: 26)).foregroundStyle(Color.quiet).lineLimit(1)
            }
            .frame(width: Measure.still.width, alignment: .leading)
        }
        .buttonStyle(CardButton())
    }
}

/// What the Twitch button opens, and the sign-in for the channels that are followed.
struct TwitchSettingsScreen: View {
    private let tv = Homes.shared.current.tv

    var body: some View {
        @Bindable var twitch = tv.twitch
        TitledPage(title: "Twitch", spacing: 24, showsProfile: true) {
            SettingLine(name: "The Twitch button", detail: "On the first page") {
                Menu(twitch.opens == .app ? "Opens the Twitch app" : "Shows live channels") {
                    Picker("The Twitch button", selection: $twitch.opens) {
                        Text("Show live channels in AirTV").tag(TwitchAccount.Opens.live)
                        Text("Open the Twitch app").tag(TwitchAccount.Opens.app)
                    }
                }
                .menuStyle(.button)
            }
            SettingLine(name: "Account", detail: detail) {
                if twitch.name != nil {
                    Button("Sign out") { twitch.signOut() }
                } else if twitch.isSigningIn {
                    Button("Cancel") { twitch.cancelSignIn() }
                } else if let client = tv.twitchClient {
                    Button("Sign in") { twitch.signIn(clientID: client) }
                }
            }
            if let code = twitch.code {
                VStack(alignment: .leading, spacing: 15) {
                    Text("On your phone, open twitch.tv/activate and enter this code.").font(.system(size: 38))
                    Text(code).font(.system(size: 96, weight: .bold)).kerning(12)
                }
                .padding(.top, 24)
            }
        }
        .pageLook()
        .onDisappear { twitch.cancelSignIn() }
    }

    private var detail: String {
        let twitch = tv.twitch
        if let name = twitch.name { return "Signed in as \(name)" }
        if twitch.isSigningIn { return twitch.code == nil ? "Asking Twitch for a code" : "Waiting for the code to be entered" }
        if tv.twitchClient == nil { return "First add your Twitch Client ID in AirTV on your iPhone or iPad, in Settings, YouTube and Twitch" }
        return twitch.problem ?? "Sign in to see the live channels you follow"
    }
}
