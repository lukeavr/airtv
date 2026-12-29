import UIKit

/// Finds this person's other iPhones and iPads while AirTV is on screen, and stays connected to them.
@MainActor
@Observable
final class OtherDevices {
    static let shared = OtherDevices()

    private(set) var all: [OtherDevice] = []
    /// The device whose remote is open.
    var remote: OtherDevice?

    @ObservationIgnored private let finder = TVFinder(type: DeviceMessage.service)
    @ObservationIgnored private var isLooking = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var keys = DeviceKeys.none

    private init() {}

    /// The TV in use and every other device: all that can play for this device.
    var sources: [any PlaybackSource] { [TVModel.shared] + all }
    var connected: [OtherDevice] { all.filter(\.isConnected) }
    var playing: [OtherDevice] { all.filter(\.isPlaying) }
    /// The device that a video is on its way to or from.
    var moving: OtherDevice? { all.first(where: \.isMoving) }

    func start() {
        guard work == nil else { return }
        work = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Call when the app comes back on screen. iOS ends the search when it freezes an app.
    func returned() {
        guard isLooking else { return }
        finder.start()
    }

    /// Opens the remote for this device.
    func open(_ device: OtherDevice) { remote = device }

    /// Nothing plays there any more.
    func ended(_ device: OtherDevice) { if remote === device { remote = nil } }

    func cancelMoves() { for device in all where device.isMoving { device.cancelMove() } }

    private func tick() {
        let app = AppModel.shared
        // While this device controls one of them, the silence of `TVControls` keeps AirTV running when it is locked.
        let isAwake = UIApplication.shared.applicationState != .background || !playing.isEmpty && TVControls.shared.isOn || all.contains(where: \.isMoving)
        guard isAwake, !app.key.isEmpty, app.settings.sharesPlayback else { return stop() }
        if keys != .own {
            stop()
            keys = .own
        }
        if !isLooking {
            isLooking = true
            finder.start()
        }
        for device in all { device.check() }
        let found = finder.found.filter { $0.details["v"] == DeviceMessage.version && $0.details["id"] != SharedPlayer.shared.id }
        all.removeAll { device in device.isGone && !found.contains { $0.details["id"] == device.sourceID } }
        for one in found {
            guard let id = one.details["id"] else { continue }
            let device: OtherDevice
            if let known = all.first(where: { $0.sourceID == id }) {
                device = known
            } else {
                device = OtherDevice(id)
                all.append(device)
            }
            guard device.needsConnection, !resolving.contains(id) else { continue }
            resolving.insert(id)
            Task {
                if let address = await TVFinder.address(of: one.endpoint), isLooking { await device.connect(address.host, address.port) }
                resolving.remove(id)
            }
        }
    }

    /// The devices whose address is being looked up.
    @ObservationIgnored private var resolving: Set<String> = []

    private func stop() {
        guard isLooking else { return }
        isLooking = false
        finder.stop()
        for device in all { device.close() }
        all = []
        TVControls.shared.update()
    }
}

extension DeviceKeys {
    /// The ones that this device has now.
    @MainActor
    static var own: DeviceKeys {
        let tv = TVModel.shared
        let groups = tv.allPaired.compactMap(\.group)
        return .init(groups: groups, key: groups.isEmpty ? AppModel.shared.key : "", main: tv.main?.group)
    }
}
