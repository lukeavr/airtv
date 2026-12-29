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
                PlaceMenu(sourceID: source.sourceID, name: source.name, symbol: source.symbol, places: places, choose: move).equatable()
                // Why another device did not take what the TV plays.
                if source is TVModel, let notice = devices.connected.lazy.compactMap(\.notice).first {
                    Text(notice).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        }
    }

    private var places: [Place] {
        // This device has to know the video before it can play or hand it over.
        let isKnown = source.video != nil || source.channel != nil
        let isYouTubeOff = source.youTube != nil && !AppModel.shared.settings.youTube
        let here = Place(
            target: .here, name: ThisDevice.kind, symbol: ThisDevice.symbol, detail: isYouTubeOff ? "Switch YouTube on in Settings first" : "This device",
            isEnabled: isKnown || source.youTube != nil && !isYouTubeOff
        )
        let now = Place(target: .now, name: source.name, symbol: source.symbol)
        if let device = source as? OtherDevice {
            return [here, now] + (device.about?.tvs ?? []).map { Place(target: .tv($0.id), name: $0.name, symbol: $0.symbol) }
        }
        return [here] + devices.connected.map {
            Place(
                target: .device($0.sourceID), name: $0.name, symbol: $0.symbol, detail: $0.isReady ? nil : "Open AirTV there first",
                isEnabled: isKnown && $0.isReady
            )
        } + [now]
    }

    private func move(to target: Place.Target) {
        switch target {
        case .here: playHere()
        case .now: break
        case .tv(let id): (source as? OtherDevice)?.move(toTV: id)
        case .device(let id): devices.connected.first { $0.sourceID == id }?.takeFromTV()
        }
    }
}

private struct Place: Equatable, Identifiable {
    enum Target: Hashable { case here, now, tv(String), device(String) }

    var target: Target
    var name: String
    var symbol: String
    var detail: String?
    var isEnabled = true

    var id: Target { target }
}

/// The button with its list. What plays is reported every second, and iOS draws an open list again each time that its view is made anew,
/// which shows as a faint flash. So this one is made anew only when something in the list has changed.
private struct PlaceMenu: View, Equatable {
    let sourceID: String
    let name: String
    let symbol: String
    let places: [Place]
    let choose: (Place.Target) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.sourceID == b.sourceID && a.name == b.name && a.symbol == b.symbol && a.places == b.places
    }

    var body: some View {
        Menu {
            Section("Play on") {
                ForEach(places) { place in
                    Toggle(isOn: Binding(get: { place.target == .now }, set: { _ in choose(place.target) })) {
                        Label(place.name, systemImage: place.symbol)
                        if let detail = place.detail { Text(detail) }
                    }
                    .disabled(!place.isEnabled)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                Text("Playing on \(name)").lineLimit(1)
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
        .accessibilityValue(name)
    }
}
