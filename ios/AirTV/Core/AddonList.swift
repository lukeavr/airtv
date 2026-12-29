import Foundation

/// An addon that was added, or removed. It matches `AddonEntry` in `shared/protocol.ts`.
struct AddonEntry: Codable, Equatable, Sendable {
    /// A hash of the address. An addon that was removed keeps only this, because its address can hold a key.
    var id: String
    /// When it was added, removed or named, in milliseconds since 1970.
    var changed: Double
    var removed: Bool?
    var address: String?
    var name: String?

    var isRemoved: Bool { removed == true || address == nil }
}

/// The addons that a main TV and the devices of one of its profiles share: for each addon, whatever was done last counts. The LG TV has
/// the same rules in addons.ts. This holds addresses, so it is only kept in the Keychain and never logged.
struct AddonList: Equatable, Sendable {
    /// The message between a TV and its devices.
    struct Message: Codable, Sendable { var entries: [AddonEntry] }

    private(set) var entries: [String: AddonEntry] = [:]
    /// The addons there are, in the order in which this device got them.
    private(set) var order: [String] = []

    /// The time of an addon from before addons were shared. Lists that differ are joined, and any later removal counts.
    static let before = 1.0
    /// Clocks are matched when devices connect, but never to the millisecond.
    private static let sameTime = 5000.0
    private static let keepRemovedFor = 365 * 24 * 60 * 60 * 1000.0
    /// More than anybody has. It keeps a faulty device from filling the memory.
    private static let most = 500

    init() {}

    /// `known` are the entries that were kept. An addon without one was added before addons were shared.
    init(_ addons: [(id: String, address: String, name: String)], known: [AddonEntry], now: Double) {
        for entry in known where !entry.isRemoved || now - entry.changed < Self.keepRemovedFor { entries[entry.id] = entry }
        for (id, address, name) in addons where entries[id]?.isRemoved != true && !order.contains(id) {
            if entries[id] == nil { entries[id] = .init(id: id, changed: Self.before, address: address, name: name) }
            order.append(id)
        }
        arrange()
    }

    var all: [AddonEntry] { entries.values.sorted { $0.id < $1.id } }
    var shown: [AddonEntry] { order.compactMap { entries[$0] } }

    /// Adds an addon, gives it another name, or removes it when there is no address. Returns what other devices have to know. `again` counts
    /// an addon that is there already as added now, so that no older removal on another device takes it away.
    mutating func set(_ id: String, address: String?, name: String?, again: Bool = false, now: Double) -> AddonEntry? {
        let old = entries[id]
        if address == nil, old?.isRemoved != false { return nil }
        if !again, let old, !old.isRemoved, address != nil, old.name == name { return nil }
        // A clock that was put back must not keep the newest action out.
        let entry = AddonEntry(id: id, changed: max(now, (old?.changed ?? 0) + 1), removed: address == nil ? true : nil, address: address, name: name)
        entries[id] = entry
        arrange()
        return entry
    }

    /// Takes in what another device knows. Returns whether it was new.
    mutating func put(_ new: AddonEntry) -> Bool {
        if let old = entries[new.id] {
            guard new.changed > old.changed else { return false }
            let isSame = old.isRemoved == new.isRemoved && (new.isRemoved || old.name == new.name || (new.name ?? "").isEmpty)
            if isSame, new.changed <= old.changed + Self.sameTime { return false }
        } else if entries.count >= Self.most { return false }
        var entry = new.isRemoved ? AddonEntry(id: new.id, changed: new.changed, removed: true) : new
        if !entry.isRemoved, (entry.name ?? "").isEmpty { entry.name = entries[new.id]?.name ?? "" }
        entries[new.id] = entry
        arrange()
        return true
    }

    private mutating func arrange() {
        order.removeAll { entries[$0]?.isRemoved != false }
        let new = entries.values.filter { !$0.isRemoved && !order.contains($0.id) }
        order += new.sorted { ($0.changed, $0.id) < ($1.changed, $1.id) }.map(\.id)
    }
}
