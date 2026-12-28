import SwiftUI

/// Says where the video plays, and moves it to another place: a TV, another iPhone or iPad, or this device.
struct MoveMenu: View {
    let source: any PlaybackSource
    /// Moves what plays there to this device.
    var playHere: () -> Void
    private let tv = TVModel.shared
    private let devices = OtherDevices.shared

    /// The other device that the video is on its way to or from.
    private var moving: OtherDevice? { (source as? OtherDevice).flatMap { $0.isMoving ? $0 : nil } ?? devices.moving }

    var body: some View {
        if let moving {
            HStack(spacing: 12) {
                ProgressView().tint(.white)
                Text(moving.step ?? (moving === source ? "Moving" : "Starting on \(moving.name)")).lineLimit(1)
                Button("Cancel") { moving.cancelMove() }.buttonStyle(.plain).fontWeight(.semibold)
            }
            .font(.headline)
            .padding(.horizontal, 22)
            .frame(minHeight: 52)
            .glassEffect(.regular, in: .capsule)
        } else {
            VStack(spacing: 10) {
                Menu {
                    Section("Play on") { places }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: source.symbol)
                        Text("Playing on \(source.name)").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 52)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel("Play on another device")
                .accessibilityValue(source.name)
                // Why another device did not take what the TV plays.
                if source is TVModel, let notice = devices.connected.lazy.compactMap(\.notice).first {
                    Text(notice).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
    }

    @ViewBuilder
    private var places: some View {
        // This device has to know the video before it can play or hand it over.
        let isKnown = source.video != nil || source.channel != nil
        place(ThisDevice.kind, ThisDevice.symbol, "This device", isHere: false, playHere).disabled(!isKnown)
        if let device = source as? OtherDevice {
            place(device.name, device.symbol, nil, isHere: true) {}
            ForEach(device.about?.tvs ?? []) { one in
                place(one.name, one.symbol, nil, isHere: false) { device.move(toTV: one.id) }
            }
        } else {
            ForEach(devices.connected, id: \.sourceID) { device in
                place(device.name, device.symbol, device.isReady ? nil : "Open AirTV there first", isHere: false) { device.takeFromTV() }
                    .disabled(!isKnown || !device.isReady)
            }
            place(tv.name, tv.symbol, nil, isHere: true) {}
        }
    }

    private func place(_ name: String, _ symbol: String, _ detail: String?, isHere: Bool, _ move: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isHere }, set: { _ in if !isHere { move() } })) {
            Label(name, systemImage: symbol)
            if let detail { Text(detail) }
        }
    }
}
