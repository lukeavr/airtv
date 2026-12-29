import Testing
@testable import AirTVCore

@Suite struct AddonTests {
    /// What two devices with their TV do: each takes in all of the other's.
    private func sync(_ first: inout AddonList, _ second: inout AddonList) {
        let (one, two) = (first.all, second.all)
        for entry in two { _ = first.put(entry) }
        for entry in one { _ = second.put(entry) }
    }

    private func list(_ names: String...) -> AddonList { AddonList(names.map { ($0, "https://\($0)", $0) }, known: [], now: 1000) }
    private func names(_ list: AddonList) -> Set<String> { Set(list.shown.compactMap(\.name)) }

    @Test func listsThatDifferAreJoined() {
        var (iPad, iPhone) = (list("a", "b"), list("b", "c"))
        sync(&iPad, &iPhone)
        #expect(names(iPad) == ["a", "b", "c"] && names(iPhone) == names(iPad))
        #expect(iPad.shown.compactMap(\.name).prefix(2) == ["a", "b"], "a device keeps its own order")
    }

    @Test func aRemovedAddonStaysAway() {
        var (iPad, iPhone, old) = (list("a", "b"), list("a", "b"), list("a", "b"))
        let gone = iPad.set("a", address: nil, name: nil, now: 50_000)
        #expect(gone == AddonEntry(id: "a", changed: 50_000, removed: true), "nothing of the address is kept")
        sync(&iPad, &iPhone)
        #expect(names(iPhone) == ["b"])
        // A device that was away for long has it still, and does not bring it back.
        sync(&old, &iPhone)
        #expect(names(old) == ["b"] && names(iPhone) == ["b"])
        // It is kept that way when AirTV starts again.
        iPad = AddonList(iPad.shown.map { ($0.id, $0.address!, $0.name!) }, known: iPad.all, now: 60_000)
        #expect(iPad.entries["a"]?.isRemoved == true)
        // Added again later, it comes back everywhere.
        let back = iPhone.set("a", address: "https://a", name: "a", now: 70_000)
        #expect(back != nil)
        sync(&iPad, &iPhone)
        #expect(names(iPad) == ["a", "b"])
        let unknown = iPad.set("c", address: nil, name: nil, now: 80_000)
        #expect(unknown == nil)
    }

    @Test func anImportCountsAsAddedNow() {
        var (iPad, iPhone) = (list("a"), list("a"))
        _ = iPhone.set("a", address: nil, name: nil, now: 50_000)
        let same = iPad.set("a", address: "https://a", name: "a", now: 60_000)
        let again = iPad.set("a", address: "https://a", name: "a", again: true, now: 60_000)
        #expect(same == nil && again != nil)
        sync(&iPad, &iPhone)
        #expect(names(iPhone) == ["a"])
    }

    @Test func clocksThatDifferAndNames() {
        var iPad = list("a")
        // The same thing seen twice is not news, which would go round between the devices.
        let echo = iPad.put(.init(id: "a", changed: 3000, address: "https://a", name: "a"))
        let renamed = iPad.put(.init(id: "a", changed: 3000, address: "https://a", name: "New"))
        let nameless = iPad.put(.init(id: "a", changed: 90_000, address: "https://a", name: ""))
        #expect(!echo && renamed && nameless && names(iPad) == ["New"])
    }
}
