import Foundation

/// Someone who uses a TV. Each profile has its own history, libraries, keys and sign-ins there, and its own iPads and iPhones.
/// It matches `Profile` in `shared/protocol.ts`.
struct Profile: Codable, Hashable, Identifiable, Sendable {
    /// The first profile is `1`.
    var id: String
    var name: String
    /// Such as `#3D7BD9`.
    var colour: String

    /// The first profile, which has everything from before there were profiles.
    static let first = "1"
    static let most = 8
    static let nameLength = 24
    /// White letters are readable on each of them.
    static let colours = ["#3D7BD9", "#C2476B", "#2E8B6B", "#A8641C", "#7A5BC7", "#B5483A", "#33808F", "#6B7280"]

    init(id: String, name: String, colour: String) { (self.id, self.name, self.colour) = (id, name, colour) }

    /// A new profile next to these others. Without a name it gets the first that is free, such as "Profile 2". The LG TV has the same rules in home.ts.
    init(id: String, name: String, among others: [Profile]) {
        self.id = id
        let clean = Self.clean(name)
        if clean.isEmpty {
            var number = others.count + 1
            while others.contains(where: { $0.name == "Profile \(number)" }) { number += 1 }
            self.name = "Profile \(number)"
        } else {
            self.name = clean
        }
        colour = Self.colours.first { colour in !others.contains { $0.colour == colour } } ?? Self.colours[others.count % Self.colours.count]
    }

    static func clean(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(nameLength))
    }

    /// The first letter of the name, or the number while the profile has no name of its own.
    var initial: String {
        let number = name.hasPrefix("Profile ") ? name.dropFirst("Profile ".count) : ""
        if !number.isEmpty, number.allSatisfy(\.isNumber) { return String(number) }
        return name.first.map { $0.uppercased() } ?? ""
    }
}

/// Which profile's keys two devices have in common, so that they may control each other.
///
/// A TV gives every profile a key of its own, and that key only to the devices of the profile. Devices of one profile find each other with it
/// when the TV is off. Another key takes its place when a device leaves the profile.
enum Groups {
    /// The keys that the other device has too, in an order that is the same on both. `tag` makes the same text of a key on both of them.
    static func common(_ own: [String], with tags: [String], tag: (String) -> String) -> [String] {
        let known = Set(tags)
        return Set(own).filter { known.contains(tag($0)) }.sorted()
    }

    /// What both devices prove that they have.
    static func secret(_ common: [String]) -> String { common.sorted().joined(separator: "|") }
}
