import SwiftUI

/// The part of the test screen for early tests T4 to T10.
struct TVSection: View {
    @EnvironmentObject private var tester: TVTester
    @EnvironmentObject private var player: PlayerModel
    @StateObject private var finder = TVFinder()
    let address: String
    @State private var code = ""
    @State private var torboxKey = ""

    private let checks = [
        "Audio track changed on the TV",
        "The right subtitles showed on the TV",
        "Picture and sound were good on the TV",
        "The change from iPad to TV felt seamless",
    ]

    var body: some View {
        Section {
            Button("Find the TV") { finder.start() }
            ForEach(finder.found) { found in
                Button("Connect to \(found.name)") { tester.connect(to: found) }
            }
            Button("Connect to the typed address") { tester.connect(address: address) }.disabled(address.isEmpty)
            if tester.needsCode {
                TextField("Six-digit code", text: $code).keyboardType(.numberPad)
                SecureField("TorBox key (optional)", text: $torboxKey)
                Button("Pair") {
                    tester.pair(code: code, torboxKey: torboxKey)
                    (code, torboxKey) = ("", "")
                }
                .disabled(code.count != 6)
            }
            Button("Check whether the TV is on") { tester.checkPower() }
            HStack {
                Text(tester.status).foregroundStyle(.secondary)
                Spacer()
                if tester.isBusy { ProgressView() }
            }
        } header: {
            Text("4. Connect to AirTV on the TV")
        } footer: {
            Text("Open AirTV on the TV before finding it.")
        }
        .disabled(tester.isBusy)

        if tester.isConnected {
            Section {
                Button("Hand off to the TV") { tester.handOff() }
                Button("Test the timing 3 times") { tester.testHolding() }
                if let state = tester.state, state.status != "idle" {
                    LabeledContent("On the TV", value: "\(state.status), \(Int(state.position)) s")
                    HStack {
                        Button("Pause") { tester.control("pause") }
                        Button("Play") { tester.control("play") }
                        Button("Forward 60") { tester.control("seek", .number(state.position + 60)) }
                        Button("Stop") { tester.control("stop") }
                    }
                    .buttonStyle(.bordered)
                    ForEach(Array(state.tracks.audio.enumerated()), id: \.offset) { index, track in
                        Button("Audio \(index + 1): \(track.language) \(track.format)") { tester.control("audio", .number(Double(index))) }
                    }
                    Button("Subtitles off") { tester.control("subtitle", .text("off")) }
                    ForEach(Array(state.tracks.text.enumerated()), id: \.offset) { index, track in
                        Button("Subtitles \(index + 1): \(track.language) \(track.format)") { tester.control("subtitle", .text("text:\(index)")) }
                    }
                }
            } header: {
                Text("5. Hand off")
            } footer: {
                Text("Play a TorBox link on this device first. The TV cannot play the sample video.")
            }
            .disabled(tester.isBusy)

            Section("What you saw") {
                ForEach(checks, id: \.self) { check in
                    HStack {
                        Text(check)
                        Spacer()
                        Button("Yes") { tester.record(check, true) }
                        Button("No") { tester.record(check, false) }
                    }
                    .buttonStyle(.bordered)
                }
                Button("Forget this TV", role: .destructive) { tester.forget() }
            }
        }

        if !tester.notes.isEmpty {
            Section("TV notes") {
                ForEach(Array(tester.notes.enumerated()), id: \.offset) { Text($0.element).font(.footnote) }
            }
        }
    }
}
