@testable import AirTVCore
import Foundation
import Testing

@Suite("Profiles")
struct ProfileTests {
    private func make(_ names: [String]) -> [Profile] {
        names.enumerated().reduce(into: []) { $0.append(Profile(id: "\($1.offset + 1)", name: $1.element, among: $0)) }
    }

    @Test("Without a name, a profile gets the first free number, as on the LG TV")
    func names() {
        #expect(make(["", "", ""]).map(\.name) == ["Profile 1", "Profile 2", "Profile 3"])
        #expect(make(["Anna", ""]).map(\.name) == ["Anna", "Profile 2"])
        #expect(make(["Profile 2", ""]).map(\.name) == ["Profile 2", "Profile 3"])
        #expect(Profile.clean("  Anna \n  Maria ") == "Anna Maria")
        #expect(Profile.clean(String(repeating: "a", count: 40)).count == Profile.nameLength)
    }

    @Test("Each profile has a colour of its own")
    func colours() {
        let all = make(Array(repeating: "", count: Profile.most))
        #expect(Set(all.map(\.colour)).count == Profile.most)
        let left = Array(all.dropFirst())
        #expect(Profile(id: "x", name: "", among: left).colour == all[0].colour)
    }

    @Test("The circle shows a letter, or the number of a profile without a name")
    func initials() {
        #expect(make(["", "anna", "Élodie", "Profile Two", "Profile 12"]).map(\.initial) == ["1", "A", "É", "P", "12"])
    }

    @Test("Reads what a TV sends")
    func json() throws {
        let sent = Data(##"{"id":"1","name":"Anna","colour":"#3D7BD9"}"##.utf8)
        #expect(try JSONDecoder().decode(Profile.self, from: sent) == Profile(id: "1", name: "Anna", colour: "#3D7BD9"))
    }
}

@Suite("Which devices may control each other")
struct GroupTests {
    private func common(_ own: [String], _ other: [String]) -> [String] { Groups.common(own, with: other.map { "t\($0)" }) { "t\($0)" } }

    @Test("Both sides find the same keys, in the same order")
    func same() {
        #expect(common(["b", "a", "c"], ["c", "x", "b"]) == ["b", "c"])
        #expect(Groups.secret(common(["b", "a", "c"], ["c", "x", "b"])) == Groups.secret(common(["c", "x", "b"], ["b", "a", "c"])))
    }

    @Test("Devices of two profiles have nothing in common")
    func other() {
        #expect(common(["a"], ["b"]).isEmpty)
        #expect(common([], ["b"]).isEmpty)
        #expect(common(["a"], []).isEmpty)
    }
}
