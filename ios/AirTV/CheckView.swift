import SwiftUI

/// One screen for the early tests, before the real library and player are built.
struct CheckView: View {
    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var wake: WakeTester
    @EnvironmentObject private var tvTester: TVTester
    @AppStorage("tvAddress") private var tvAddress = ""
    @AppStorage("shortcutName") private var shortcutName = ""
    @State private var link: String?
    @State private var linkProblem = false
    @State private var style = WakeNotification.Style.silent

    var body: some View {
        VStack(spacing: 0) {
            PlayerSurface()
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxHeight: 420)
                .frame(maxWidth: .infinity)
                .background(.black)
            Form {
                playback
                automation
                tv
                TVSection(address: address)
                report
            }
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-playSample") { await checkSample() }
            #endif
        }
    }

    #if DEBUG
    /// Used by the GitHub build: plays the sample and saves the report for the build to read.
    private func checkSample() async {
        player.playSample()
        let file = URL.documentsDirectory.appending(path: "report.txt")
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let text = Report.text(player: player.state, wake: wake, tv: tvTester) + "\nPosition: \(player.state.position)\n"
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
    }
    #endif

    private var playback: some View {
        Section {
            Button("Play the sample video") { player.playSample() }
            HStack {
                PasteButton(payloadType: String.self) { text in paste(text.first) }
                Text(link == nil ? "Copy a TorBox video link, then paste it here" : "Link ready")
                    .foregroundStyle(.secondary)
            }
            if linkProblem { Text("That is not a video link.").foregroundStyle(.red) }
            if let link {
                Button("Play the link") { player.play(link, at: 0) }
                Button("Play the link from 5 minutes") { player.play(link, at: 300) }
            }
            if player.state.loaded {
                HStack {
                    Button("Back 10") { player.skip(-10) }
                    Button(player.state.paused ? "Play" : "Pause") { player.togglePause() }
                    Button("Forward 10") { player.skip(10) }
                }
                .buttonStyle(.bordered)
                trackPicker("Audio", .audio)
                trackPicker("Subtitles", .sub)
            }
            LabeledContent("Status", value: playbackStatus)
        } header: {
            Text("1. Playback")
        }
    }

    private var automation: some View {
        Section {
            Button("Test the automation 10 times") { wake.runTenTimes() }.disabled(wake.isBusy)
            ForEach(wake.runs) { Text($0.summary).font(.footnote) }
            progress
        } header: {
            Text("2. Wake automation")
        } footer: {
            Text("Set up the automation in Shortcuts first. Keep a video playing. The TV can be on.")
        }
    }

    private var tv: some View {
        Section {
            TextField("TV address, such as 192.168.x.x", text: $tvAddress)
                .keyboardType(.decimalPad)
                .autocorrectionDisabled()
            Picker("Notification", selection: $style) {
                ForEach(WakeNotification.Style.allCases) { Text($0.rawValue).tag($0) }
            }
            Button("Wake the TV") { wake.wakeTV(at: address, style: style) }
                .disabled(wake.isBusy || address.isEmpty)
            TextField("Shortcut name, for the backup", text: $shortcutName)
                .autocorrectionDisabled()
            Button("Use the backup, which opens Shortcuts") {
                wake.openShortcut(named: shortcutName, thenWaitFor: address)
            }
            .disabled(wake.isBusy || shortcutName.isEmpty)
            ForEach(Array(wake.notes.enumerated()), id: \.offset) { Text($0.element).font(.footnote) }
            progress
        } header: {
            Text("3. Wake the TV")
        } footer: {
            Text("Switch the TV off and wait 2 minutes first. The address stays on this device.")
        }
    }

    private var report: some View {
        Section {
            ShareLink("Share the report", item: Report.text(player: player.state, wake: wake, tv: tvTester))
        } header: {
            Text("6. Report")
        } footer: {
            Text("The report has no links, names or addresses.")
        }
    }

    @ViewBuilder
    private var progress: some View {
        if !wake.status.isEmpty {
            HStack {
                Text(wake.status)
                Spacer()
                if wake.isBusy { Button("Stop") { wake.cancel() } }
            }
        }
    }

    private func trackPicker(_ title: String, _ kind: PlayerTrack.Kind) -> some View {
        let tracks = player.state.tracks.filter { $0.kind == kind }
        return Picker(title, selection: Binding(
            get: { tracks.first(where: \.selected)?.number },
            set: { player.select(kind, number: $0) }
        )) {
            Text("Off").tag(Int?.none)
            ForEach(tracks) { track in
                Text("\(track.number): \(track.language.isEmpty ? "Unknown" : track.language), \(track.codec)")
                    .tag(Int?.some(track.number))
            }
        }
    }

    private var address: String {
        // Some regional keyboards type a comma instead of a full stop.
        tvAddress.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
    }

    private var playbackStatus: String {
        let state = player.state
        if let failure = state.failure { return failure }
        guard let start = state.startTime else { return state.loaded ? "Loading" : "Nothing playing" }
        let position = Duration.seconds(state.position).formatted(.time(pattern: .hourMinuteSecond))
        return "\(position), started in \(seconds(start))\(state.buffering ? ", buffering" : "")"
    }

    private func paste(_ text: String?) {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let valid = URL(string: text)?.scheme?.hasPrefix("http") == true
        link = valid ? text : nil
        linkProblem = !valid
    }
}
