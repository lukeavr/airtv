import SwiftUI

/// A plain remote for the video on the other iPhone or iPad, with what the test has to find out. It is not the final design.
struct DeviceTestPage: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var dragged: Double?
    @State private var volume: Double?
    private let remote = DeviceRemote.shared

    var body: some View {
        CardForm {
            if let state = remote.state {
                playing(state)
                results(state)
            } else {
                waiting
            }
        }
        .onAppear { remote.start() }
        .onDisappear { remote.stop() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { remote.returned() } }
    }

    private var waiting: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text("Looking for a video on your other device")
            }
            if let problem = remote.problem { Text(problem) }
            if let length = remote.lastLength { LabeledContent("Last connection", value: Self.time(length)) }
            if remote.losses > 0 { LabeledContent("Connections ended", value: "\(remote.losses)") }
        } footer: {
            Text("Open a video in this version of AirTV on your other iPhone or iPad. Both need the same Wi-Fi and the same TorBox key. If nothing appears, check on both that Local Network is on for AirTV in iOS Settings, under Privacy & Security.")
        }
    }

    private func playing(_ state: DeviceMessage.State) -> some View {
        Section {
            Text(state.title).font(.headline)
            // The other device reports once a second. In between, the position moves by itself.
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let position = dragged ?? remote.livePosition
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { position }, set: { dragged = $0 }), in: 0...max(1, state.duration)) {
                        Text("Position")
                    } onEditingChanged: { isEditing in
                        if !isEditing, let target = dragged {
                            remote.seek(to: target)
                            dragged = nil
                        }
                    }
                    HStack {
                        Text(clock(position))
                        Spacer()
                        Text("-" + clock(max(0, state.duration - position)))
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 40) {
                Button("Back 10 seconds", systemImage: "10.arrow.trianglehead.counterclockwise") { remote.seek(to: remote.livePosition - 10) }
                Button(state.isPaused ? "Play" : "Pause", systemImage: state.isPaused ? "play.fill" : "pause.fill") { remote.setPaused(!state.isPaused) }
                    .frame(width: 44)
                Button("Forward 10 seconds", systemImage: "10.arrow.trianglehead.clockwise") { remote.seek(to: remote.livePosition + 10) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            HStack(spacing: 14) {
                Image(systemName: "speaker.fill")
                Slider(value: Binding(get: { volume ?? state.volume }, set: { volume = $0 }), in: 0...1) {
                    Text("Volume")
                } onEditingChanged: { isEditing in
                    guard !isEditing, let wanted = volume else { return }
                    remote.setVolume(wanted)
                    Task {
                        // Then it shows the volume that the other device really has.
                        try? await Task.sleep(for: .seconds(1.5))
                        volume = nil
                    }
                }
                Image(systemName: "speaker.wave.3.fill")
            }
            .foregroundStyle(.secondary)
        } header: {
            Text("On \(state.name)")
        }
    }

    private func results(_ state: DeviceMessage.State) -> some View {
        Section {
            LabeledContent("Connected after", value: remote.connectTime.map(seconds) ?? "")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LabeledContent("Connected for", value: Self.time(context.date.timeIntervalSince(remote.connectedAt ?? context.date)))
            }
            LabeledContent("Video is", value: Self.place(state.place))
            LabeledContent("Longest silence", value: seconds(remote.longestSilence))
            LabeledContent("Connections ended", value: "\(remote.losses)")
            if let time = remote.answerTime { LabeledContent("Play or pause answered in", value: String(format: "%.2f s", time)) }
        } header: {
            Text("Test results")
        } footer: {
            Text("Leave this page open during the test. You can lock this device. The results are also in the problem report.")
        }
    }

    private static func place(_ place: String) -> String {
        switch place {
        case "screen": "On screen"
        case "window": "In the small window"
        default: "Off screen"
        }
    }

    private static func time(_ length: Double) -> String {
        let whole = Int(max(0, length))
        return whole < 60 ? "\(whole) s" : "\(whole / 60) min \(whole % 60) s"
    }
}
