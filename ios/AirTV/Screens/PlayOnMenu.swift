import SwiftUI

/// The list that the TV button in the player opens: the TVs, and this person's other iPhones and iPads.
struct PlayOnMenu: View {
    /// Hands what plays here to the TV in use.
    var play: () -> Void
    /// Hands what plays here to another iPhone or iPad. Nil for YouTube, which can only go to a TV.
    var playOn: ((OtherDevice) -> Void)?
    /// Nil where a TV cannot be added.
    var addTV: (() -> Void)?
    var done: () -> Void
    private let tv = TVModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Play on").font(.headline).padding(.horizontal, 20).padding(.vertical, 12)
            row(UIDevice.current.name, UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone", "Playing here", chosen: true, done)
            if tv.paired != nil {
                row(tv.name, tv.symbol, status, chosen: false) {
                    play()
                    done()
                }
                .accessibilityIdentifier("tv")
                ForEach(tv.allPaired.filter { $0.id != tv.paired?.id }) { other in
                    row(other.name, other.symbol, other.id == tv.main?.id ? "Main TV" : other.title, chosen: false) {
                        tv.choose(other.id)
                        play()
                        done()
                    }
                }
            }
            if let playOn {
                ForEach(OtherDevices.shared.connected, id: \.sourceID) { device in
                    row(device.name, device.symbol, device.isPlaying ? "Playing \(device.playingName ?? "a video")" : device.isReady ? "Ready" : "Open AirTV there first", chosen: false) {
                        playOn(device)
                        done()
                    }
                    .disabled(!device.isReady)
                }
            }
            if let addTV {
                row(tv.paired == nil ? "Add a TV" : "Add another TV", "plus", nil, chosen: false) {
                    done()
                    addTV()
                }
            }
        }
        .padding(.vertical, 8)
        .frame(minWidth: 300)
        .task { await tv.check() }
    }

    private var status: String {
        if tv.needsProfile { return "Choose your profile first, in Settings" }
        if let busy = tv.busy { return "In use by \(busy)" }
        if tv.isPlaying { return "Playing \(tv.playingName ?? "a video")" }
        if YouTubeOnTV.shared.isPlaying { return "Playing \(YouTubeOnTV.shared.name ?? "YouTube")" }
        return switch tv.power {
        case .unknown, .checking: "Checking"
        case .ready: "Ready"
        case .on: "On"
        case .off: tv.isAppleTV && tv.paired?.remoteKey == nil ? "AirTV is not open there" : "Off, will be switched on"
        }
    }

    private func row(_ title: String, _ symbol: String, _ detail: String?, chosen: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 16)
                if chosen { Image(systemName: "checkmark").foregroundStyle(Color.accentLine) }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// How the handoff is going, in a line over the video.
struct HandoffLine: View {
    var tryAgain: () -> Void
    private let tv = TVModel.shared

    var body: some View {
        if let step = tv.step {
            line {
                if step != .stayedOff, !isAsking(step) { ProgressView().tint(.white) }
                Text(tv.text(for: step)).fixedSize(horizontal: false, vertical: true)
                if isAsking(step) {
                    Button("Replace") { tv.replaceOther() }
                    Button("Cancel") { tv.cancelHandoff() }
                } else if step == .stayedOff {
                    Button("Try again", action: tryAgain)
                    Button("Keep watching here") { tv.cancelHandoff() }
                } else {
                    Button("Cancel") { tv.cancelHandoff() }
                }
            }
        } else if let device = OtherDevices.shared.moving {
            line {
                ProgressView().tint(.white)
                Text("Starting on \(device.name)")
                Button("Cancel") { device.cancelMove() }
            }
        } else if let notice = tv.notice ?? deviceNotice {
            line {
                Text(notice).fixedSize(horizontal: false, vertical: true)
                Button("OK", action: clear)
            }
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { clear() }
            }
        }
    }

    private func isAsking(_ step: TVModel.Step) -> Bool { if case .asking = step { true } else { false } }

    private var deviceNotice: String? { OtherDevices.shared.connected.lazy.compactMap(\.notice).first }

    private func clear() {
        tv.notice = nil
        for device in OtherDevices.shared.all { device.clearNotice() }
    }

    private func line(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 14, content: content)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .glassEffect(.clear, in: .rect(cornerRadius: 22))
            .padding(.horizontal, 20)
    }
}
