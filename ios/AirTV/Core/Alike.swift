import Foundation

/// Finds names that differ in only a few numbers or letters.
enum Alike {
    /// The places of the names that belong together, in groups of two or more. Names with different years never do.
    static func groups(_ all: [(name: String, year: Int?)]) -> [[Int]] {
        let shapes = all.map { shape($0.name) }
        var leaders = Array(all.indices)
        func leader(_ place: Int) -> Int {
            var place = place
            while leaders[place] != place { place = leaders[place] }
            return place
        }
        // Names that are alike are close to each other when sorted from the front or from the back, so only neighbours are compared.
        let orders: [[[Character]]] = [shapes, shapes.map { Array($0.reversed()) }]
        for keys in orders {
            let order = all.indices.sorted { String(keys[$0]) < String(keys[$1]) }
            for (at, first) in order.enumerated() {
                for second in order[(at + 1)...].prefix(neighbours) where isClose(shapes[first], shapes[second]) {
                    if let one = all[first].year, let other = all[second].year, one != other { continue }
                    leaders[leader(second)] = leader(first)
                }
            }
        }
        return Dictionary(grouping: all.indices, by: leader).values.filter { group in
            // A name without a year could otherwise join two names with different ones.
            group.count > 1 && Set(group.compactMap { all[$0].year }).count < 2
        }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// What the names have in common: their start, or else the first name.
    static func name(_ names: [String]) -> String {
        guard var shared = names.first else { return "" }
        for name in names { shared = shared.commonPrefix(with: name, options: .caseInsensitive) }
        // Half a word or number is not part of the name.
        if names.contains(where: { $0.count > shared.count && isWord($0, at: shared.count) }), let last = shared.last, last.isLetter || last.isNumber {
            shared = shared.lastIndex(where: { !$0.isLetter && !$0.isNumber }).map { String(shared[..<$0]) } ?? ""
        }
        let result = Title.undivided(shared)
        return result.filter(\.isLetter).count >= fewestLetters ? result : names[0]
    }

    private static let neighbours = 3
    private static let fewestLetters = 3
    private static let mostChanges = 3

    private static func isWord(_ text: String, at place: Int) -> Bool {
        let next = text[text.index(text.startIndex, offsetBy: place)]
        return next.isLetter || next.isNumber
    }

    /// The name with every number as one sign.
    private static func shape(_ name: String) -> [Character] {
        var shape: [Character] = []
        for letter in Guess.plain(name) {
            if letter.isNumber {
                if shape.last != "#" { shape.append("#") }
            } else { shape.append(letter) }
        }
        return shape
    }

    private static func isClose(_ first: [Character], _ second: [Character]) -> Bool {
        if first == second { return first.count(where: \.isLetter) >= fewestLetters && first.contains("#") }
        // One change for every seven signs, and no more than three.
        let most = min(mostChanges, min(first.count, second.count) / 7)
        return most > 0 && abs(first.count - second.count) <= most && changes(first, second) <= most
    }

    /// How many letters have to be changed, added or removed.
    private static func changes(_ first: [Character], _ second: [Character]) -> Int {
        var row = Array(0...second.count)
        for (at, letter) in first.enumerated() {
            var corner = row[0]
            row[0] = at + 1
            for (place, other) in second.enumerated() {
                let straight = corner + (letter == other ? 0 : 1)
                corner = row[place + 1]
                row[place + 1] = min(straight, corner + 1, row[place] + 1)
            }
        }
        return row[second.count]
    }
}
