import Foundation
import Testing
@testable import Homes

/// The Apple TV's hub with two people's devices, from the data of a version without profiles. Each test goes on where the one before it ended.
@Suite("Profiles on an Apple TV", .serialized)
@MainActor
struct HomesTests {
    static let old = "old-device", oldSecret = "secret"
    static var second = "", secondSecret = "", secondProfile = "", oldGroup = ""
    var hub: TVModel { TVModel.shared }

    // MARK: A device

    static func now() -> Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }

    func connect() -> HubLink {
        if HubListener.newest == nil { hub.listen() }
        HubListener.newest!.onConnection(NWConnection())
        return HubLink.newest!
    }

    func send(_ link: HubLink, _ type: String, _ body: [String: Any] = [:]) {
        link.onMessage(try! JSONSerialization.data(withJSONObject: ["v": 1, "type": type, "id": "x", "body": body]))
    }

    func hello(_ id: String, _ secret: String) -> HubLink {
        let link = connect()
        send(link, "hello", ["deviceId": id, "secret": secret, "time": Self.now(), "lastSync": 0])
        return link
    }

    var first: HubLink { hello(Self.old, Self.oldSecret) }
    var other: HubLink { hello(Self.second, Self.secondSecret) }

    func record(_ file: String, _ position: Double) -> [String: Any] {
        ["file": file, "title": "T", "folder": "F", "position": position, "duration": 1000, "watched": false, "changed": Self.now(), "device": "iPad"]
    }

    func files(_ link: HubLink) -> Set<String> {
        Set(link.all("positions").flatMap { $0["records"] as? [[String: Any]] ?? [] }.compactMap { $0["file"] as? String })
    }

    func id(_ body: [String: Any]?) -> String? { (body?["profile"] as? [String: Any])?["id"] as? String }

    func handOff(_ link: HubLink, _ file: String, replaces: Bool = false) {
        var body: [String: Any] = [
            "file": file, "link": "", "title": "Secret title", "folder": "", "position": 100, "duration": 1000, "audio": 0, "subtitle": "off",
            "srt": [], "next": [], "tracks": ["audio": [], "text": []], "deviceName": "iPad",
        ]
        if replaces { body["replaces"] = true }
        send(link, "handoff", body)
    }

    func pair(_ id: String) -> HubLink {
        let link = connect()
        send(link, "pair.start", ["deviceId": id, "deviceName": "iPhone"])
        send(link, "pair.code", ["code": hub.code ?? ""])
        return link
    }

    func home(_ id: String) -> Home { Homes.shared.home(id) }
    func settle() async { try? await Task.sleep(for: .milliseconds(200)) }

    // MARK: Tests

    @Test("1. Everything from before belongs to the first profile, and its device needs no new code")
    func upgrade() throws {
        let hash = SHA256.hash(data: Data(Self.oldSecret.utf8)).map { String(format: "%02x", $0) }.joined()
        Keychain.set(try JSONSerialization.data(withJSONObject: [
            "tvId": "tv", "name": "Living Room", "devices": [["id": Self.old, "name": "iPad", "secretHash": hash]],
        ]), for: "hub")
        Keychain.set("first-key", for: "torbox")
        var positions = Positions()
        positions.put(PositionRecord(file: "torrent:1:1", title: "T", folder: "F", position: 5, duration: 100, watched: false, changed: 1000, device: "iPad"))
        SavedFile<Positions>("positions").save(positions)
        SavedFile<Message.Look>("look").save(.init(accent: "#112233", onAccent: "#FFFFFF", picture: "", art: true, changed: 7))

        #expect(hub.profiles.map(\.id) == ["1"])
        #expect(Homes.shared.current.id == "1")
        #expect(AppModel.shared.key == "first-key")
        #expect(AppModel.shared.positions.records["torrent:1:1"]?.position == 5)
        let link = first
        let welcome = try #require(link.all("welcome").first)
        #expect(id(welcome) == "1")
        #expect(welcome["hasKey"] as? Bool == true)
        #expect(welcome["look"] as? Double == 7)
        #expect((welcome["profiles"] as? [Any])?.count == 1)
        Self.oldGroup = try #require(welcome["group"] as? String)
        #expect(Self.oldGroup.count == 64)
        #expect(files(link) == ["torrent:1:1"])
        #expect(hub.connected == 1)
    }

    @Test("2. With one profile, a new device joins it without a question")
    func joins() throws {
        let link = pair("guest")
        let done = try #require(link.all("pair.done").first)
        #expect(id(done) == "1")
        #expect(done["group"] as? String == Self.oldGroup)
        let secret = try #require(done["secret"] as? String)
        send(link, "device.forget")
        #expect(link.isClosed)
        #expect(hello("guest", secret).all("error").first?["code"] as? String == "notPaired")
        // The device that stays gets another key, and nothing else changes for it.
        let group = first.all("welcome").first?["group"] as? String
        #expect(group != nil && group != Self.oldGroup)
        #expect(AppModel.shared.key == "first-key")
        Self.oldGroup = group ?? ""
    }

    @Test("3. With two profiles, a new device shares nothing until it has chosen")
    func chooses() async throws {
        Self.secondProfile = try #require(hub.addProfile(" Anna ")).id
        #expect(hub.profiles.map(\.name) == ["Profile 1", "Anna"])
        let link = pair("second")
        let done = try #require(link.all("pair.done").first)
        #expect(done["profile"] == nil && done["group"] == nil)
        (Self.second, Self.secondSecret) = ("second", done["secret"] as? String ?? "")
        let again = other
        #expect(again.all("welcome").first?["hasKey"] as? Bool == true)
        #expect(files(again).isEmpty && again.all("local").isEmpty)
        send(again, "positions", ["records": [record("torrent:9:9", 9)]])
        send(again, "key.set", ["torboxKey": "stolen"])
        handOff(again, "torrent:9:9")
        #expect(again.all("failed").first?["reason"] as? String == "noProfile")
        await settle()
        #expect(TVPlayback.shared.state.status == "idle")
        for one in ["1", Self.secondProfile] { #expect(home(one).app.positions.records["torrent:9:9"] == nil && home(one).app.key != "stolen") }

        send(again, "profile.set", ["id": "nobody"])
        #expect(again.all("error").first?["code"] as? String == "profile")
        send(again, "profile.set", ["id": Self.secondProfile])
        #expect(id(again.all("profile.done").first) == Self.secondProfile)
        #expect(again.isClosed)
        let welcome = other.all("welcome").first
        #expect(id(welcome) == Self.secondProfile)
        #expect(welcome?["hasKey"] as? Bool == false)
        #expect(welcome?["look"] as? Double == 0)
        #expect(welcome?["group"] as? String != Self.oldGroup)
    }

    @Test("4. What one profile's device sends reaches only that profile, also when it is not on the screen")
    func apart() async throws {
        let (a, b) = (first, other)
        #expect(files(b).isEmpty)
        a.clear()
        b.clear()
        send(b, "positions", ["records": [record("torrent:2:2", 22)]])
        send(b, "key.set", ["torboxKey": "second-key"])
        send(b, "look.set", ["accent": "#445566", "onAccent": "#000000", "picture": "", "art": false, "changed": 50])
        send(b, "online.set", ["youTube": true, "changed": 60])
        // The same choice again adds what an app from before 0.35 left out, and a device without a Client ID does not take it away.
        send(b, "online.set", ["youTube": true, "twitch": true, "twitchClient": "sampleclient", "changed": 60])
        send(b, "online.set", ["youTube": true, "twitch": true, "changed": 61])
        send(b, "stremio.set", ["addons": [["address": "https://example.com/manifest.json", "name": "Addon"]]])
        send(b, "choices", ["audioLanguage": "af", "subtitleLanguage": "nl", "showHidden": false])
        send(b, "upnext", ["read": Self.now(), "hidden": [:], "episodes": [["show": 77, "name": "S", "season": 1, "episode": 2, "time": 5]]])
        send(b, "local", ["entries": [["id": "movie:603", "changed": Self.now(), "name": "Mine"]]])
        send(b, "trakt.set", ["clientId": "c", "access": "a", "refresh": "r", "expiresIn": 90000])
        await settle()
        let (one, two) = (home("1"), home(Self.secondProfile))
        #expect(two.app.positions.records["torrent:2:2"]?.position == 22)
        #expect(two.app.key == "second-key")
        #expect(two.appearance.changed == 50)
        #expect(two.tv.showsYouTube && two.tv.showsTwitch && two.tv.twitchClient == "sampleclient")
        two.tv.watched(try #require(TwitchChannel("sample_two")))
        two.tv.watched(try #require(TwitchChannel("sample_one")))
        two.tv.watched(try #require(TwitchChannel("sample_two")))
        #expect(two.tv.channels == ["sample_two", "sample_one"] && one.tv.channels.isEmpty)
        #expect(two.app.settings.audioLanguage == "af")
        #expect(two.app.upNext.episodes?.first?.show == 77)
        #expect(two.trakt.isSignedIn)
        #expect(two.local.library.all.map(\.name) == ["Mine"])
        #expect(two.stremio.forTV.map(\.name) == ["Addon"])

        #expect(one.app.positions.records["torrent:2:2"] == nil)
        #expect(one.app.key == "first-key")
        #expect(one.appearance.changed == 7)
        #expect(!one.tv.showsYouTube && !one.tv.showsTwitch)
        #expect(one.app.settings.audioLanguage == "en")
        #expect(one.app.upNext.episodes == nil)
        #expect(!one.trakt.isSignedIn)
        #expect(one.stremio.forTV.isEmpty)
        #expect(one.local.library.all.isEmpty)
        // Nothing of it goes to the first profile's device.
        #expect(a.received.isEmpty)
        #expect(Homes.shared.current.id == "1")
        // Saved apart, so it is the same after AirTV has been closed.
        let (oneAgain, twoAgain) = (Home("1"), Home(Self.secondProfile))
        #expect(Set(oneAgain.app.positions.records.keys) == ["torrent:1:1"])
        #expect(Set(twoAgain.app.positions.records.keys) == ["torrent:2:2"])
        #expect(oneAgain.app.key == "first-key" && twoAgain.app.key == "second-key")
        #expect(twoAgain.trakt.isSignedIn && !oneAgain.trakt.isSignedIn)
        #expect(twoAgain.app.settings.audioLanguage == "af" && oneAgain.app.settings.audioLanguage == "en")
        #expect(twoAgain.tv.showsYouTube && !oneAgain.tv.showsYouTube)
        #expect(twoAgain.stremio.forTV.count == 1 && oneAgain.stremio.forTV.isEmpty)
        #expect(twoAgain.local.library.all.count == two.local.library.all.count && oneAgain.local.library.all.isEmpty)

        // An addon that is added here goes to the profile's devices only, and one that a device removes goes here too, also after a restart.
        two.stremio.restore(addons: [("https://two.example", "Two")])
        let entry = try #require((b.all("addons").last?["entries"] as? [[String: Any]])?.last)
        #expect(entry["address"] as? String == "https://two.example" && a.all("addons").isEmpty)
        send(b, "addons", ["entries": [["id": entry["id"]!, "changed": Self.now() + 10, "removed": true]]])
        await settle()
        #expect(two.stremio.forTV.map(\.name) == ["Addon"])
        #expect(Home(Self.secondProfile).stremio.shared.map(\.isRemoved).sorted { !$0 && $1 } == [false, true])
        // Another source of the same episode starts where the first was left, a little earlier.
        let place = TitleCard.Place(season: 1, episode: 2)
        let link = FileID(linked: TitleID(.show, 77), place)
        two.app.merge([PositionRecord(file: link.description, title: "", folder: "S", position: 500, duration: 1000, watched: false, changed: Self.now(), device: "iPad")])
        two.stremio.take(.init(id: "show:77", name: "S", kind: .show, season: 1, episode: 2, provider: "Other"), for: FileID("torrent:9:9")!)
        let other = Video(id: FileID("torrent:9:9")!, title: "S", fileName: "", size: 0, added: .now, folder: "", folderName: "")
        #expect(two.titles.start(of: other) == 490)
        #expect(two.titles.start(of: two.stremio.video(link)!) == 500)
    }

    @Test("5. Another profile hears only that the TV is in use, and has no remote for it")
    func busy() throws {
        let (a, b) = (first, other)
        b.clear()
        handOff(a, "torrent:1:5")
        #expect(a.all("state").last?["file"] as? String == "torrent:1:5")
        let told = b.all("state")
        #expect(told.count == 1)
        #expect(told[0]["busy"] as? String == "Profile 1")
        #expect(told[0]["status"] as? String == "idle" && told[0]["file"] == nil && told[0]["title"] == nil)
        hub.sendState()
        #expect(b.all("state").count == 1)
        send(b, "control", ["action": "stop"])
        #expect(TVPlayback.shared.controls.isEmpty)
        send(a, "control", ["action": "pause"])
        #expect(TVPlayback.shared.controls == ["pause"])
        #expect(other.all("welcome").first.flatMap { $0["state"] as? [String: Any] }?["busy"] as? String == "Profile 1")
    }

    @Test("6. A video of another profile is replaced only after the question, and its place is saved for its own profile")
    func replaces() {
        let (a, b) = (first, other)
        TVNavigation.shared.people = .who
        handOff(b, "torrent:2:6")
        #expect(b.all("failed").first?["reason"] as? String == "busy")
        #expect(Homes.shared.current.id == "1")
        #expect(TVPlayback.shared.state.file == "torrent:1:5")
        a.clear()
        b.clear()
        handOff(b, "torrent:2:6", replaces: true)
        #expect(Homes.shared.current.id == Self.secondProfile && hub.activeProfile == Self.secondProfile)
        #expect(TVNavigation.shared.people == nil)
        #expect(TVPlayback.shared.state.file == "torrent:2:6")
        #expect(home("1").app.positions.records["torrent:1:5"]?.position == 101)
        #expect(home(Self.secondProfile).app.positions.records["torrent:1:5"] == nil)
        #expect(files(a) == ["torrent:1:5"] && files(b).isEmpty)
        #expect(a.all("state").last?["busy"] as? String == "Anna")
        #expect(!a.all("state").contains { $0["file"] as? String == "torrent:2:6" })
        #expect(b.all("state").last?["file"] as? String == "torrent:2:6")
        // Without anything playing, the TV changes at once.
        TVPlayback.shared.stop()
        #expect(a.all("state").last?["busy"] == nil)
        handOff(a, "torrent:1:6")
        #expect(Homes.shared.current.id == "1")
        TVPlayback.shared.stop()
        #expect(home("1").app.positions.records["torrent:2:6"] == nil)
        #expect(home(Self.secondProfile).app.positions.records["torrent:2:6"]?.position == 101)
    }

    @Test("7. Choosing another profile on the TV keeps both, and the last choice is remembered")
    func switches() throws {
        hub.chooseProfile(Self.secondProfile)
        #expect(AppModel.shared.key == "second-key" && Appearance.shared.changed == 50)
        let saved = try #require(JSONSerialization.jsonObject(with: Keychain.data("hub")!) as? [String: Any])
        #expect(saved["active"] as? String == Self.secondProfile)
        hub.renameProfile("1", "Luke")
        #expect(first.all("welcome").first.flatMap { ($0["profile"] as? [String: Any])?["name"] as? String } == "Luke")
    }

    @Test("8. A device can move to a new profile, which starts empty, and its old profile gets another key")
    func moves() throws {
        let before = first.all("welcome").first?["group"] as? String
        let link = pair("third")
        let secret = try #require(link.all("pair.done").first?["secret"] as? String)
        send(link, "profile.set", ["id": "1"])
        let again = hello("third", secret)
        #expect(again.all("welcome").first?["group"] as? String == before)
        #expect(files(again).contains("torrent:1:1"))
        send(again, "profile.set", ["name": "Kids"])
        let kids = try #require(id(again.all("profile.done").first))
        let moved = hello("third", secret)
        #expect(id(moved.all("welcome").first) == kids && files(moved).isEmpty)
        #expect(moved.all("welcome").first?["hasKey"] as? Bool == false)
        #expect(first.all("welcome").first?["group"] as? String != before)
        send(moved, "key.set", ["torboxKey": "kids-key"])

        // Its last device leaves: only that profile loses its sign-ins. The TV unlinks only devices of the profile on the screen.
        let device = try #require(hub.linkedDevices(of: kids).first)
        let shown = hub.activeProfile
        hub.unlink(device)
        #expect(hub.linkedDevices(of: kids) == [device])
        hub.chooseProfile(kids)
        hub.unlink(device)
        #expect(moved.isClosed && hub.linkedDevices(of: kids).isEmpty)
        hub.chooseProfile(shown)
        #expect(home(kids).app.key.isEmpty && Keychain.text("profile.\(kids).torbox") == nil)
        #expect(home("1").app.key == "first-key" && home(Self.secondProfile).app.key == "second-key")
        #expect(home("1").app.positions.records["torrent:1:1"] != nil)
        #expect(hub.profiles.count == 3)
        hub.removeProfile(kids)
        #expect(hub.profiles.count == 2)
    }

    @Test("9. Removing a profile deletes only its own data, and its devices choose again")
    func removes() async throws {
        let (a, b) = (first, other)
        let folder = URL.airTV.appending(path: "profiles/\(Self.secondProfile)")
        #expect(FileManager.default.fileExists(atPath: folder.path))
        let kept = home("1").app.positions.records
        // It is on the screen, so the other one takes its place.
        #expect(hub.activeProfile == Self.secondProfile)
        hub.removeProfile(Self.secondProfile)
        await settle()
        #expect(b.isClosed && !a.isClosed)
        #expect(hub.activeProfile == "1" && Homes.shared.current.id == "1")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(!Keychain.all.keys.contains { $0.contains(Self.secondProfile) })
        #expect(!UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.contains(Self.secondProfile) })
        #expect(home("1").app.positions.records == kept && AppModel.shared.key == "first-key")
        // Also with one profile left, so that two histories never come together by themselves.
        let again = other
        #expect(id(again.all("welcome").first) == nil && files(again).isEmpty)
        // The last profile stays.
        hub.removeProfile("1")
        #expect(hub.profiles.map(\.id) == ["1"])
        #expect(AppModel.shared.key == "first-key")
    }

    @Test("10. No more than eight profiles")
    func most() {
        for _ in 0..<20 { hub.addProfile("") }
        #expect(hub.profiles.count == Profile.most)
        let link = first
        send(link, "profile.set", ["name": "Ninth"])
        #expect(link.all("error").first?["code"] as? String == "profile" && !link.isClosed)
    }

    @Test("11. The first profile can be removed too, and nothing of it is left")
    func removesFirst() async {
        let next = hub.profiles[1].id
        hub.removeProfile("1")
        await settle()
        #expect(hub.activeProfile == next && Homes.shared.current.id == next)
        #expect(Keychain.text("torbox") == nil)
        #expect(Home("1").app.positions.records.isEmpty)
        #expect(id(first.all("welcome").first) == nil)
    }
}

/// Two iPhones or iPads that find each other. The rule is the same with the TV on or off.
@Suite("Which devices may control each other")
struct DeviceKeysTests {
    /// Whether both sides end up with the same proof, and whether they share watch history.
    func meet(_ remote: DeviceKeys, _ player: DeviceKeys) -> (isAllowed: Bool, history: [Bool]) {
        let nonce = DeviceMessage.nonce()
        let hello = remote.tags(nonce)
        let common = player.common(with: hello, nonce)
        let secret = player.secret(common, with: hello)
        let answer = player.tags(nonce).filter(hello.contains)
        let same = remote.common(with: answer, nonce)
        let own = remote.secret(same, with: answer)
        return (own != nil && own == secret, [remote.sharesHistory(same), player.sharesHistory(common)])
    }

    func linked(_ groups: String...) -> DeviceKeys { DeviceKeys(groups: groups, key: "", main: groups.first) }
    func unlinked(_ key: String) -> DeviceKeys { DeviceKeys(groups: [], key: key, main: nil) }

    @Test("The same profile on the same TV, with or without other TVs")
    func same() {
        #expect(meet(linked("a"), linked("a")) == (true, [true, true]))
        #expect(meet(linked("a", "b"), linked("c", "a")).isAllowed)
        #expect(meet(linked("a", "b"), linked("b", "a")).isAllowed)
        // History goes only between devices that share it with the same main TV.
        #expect(meet(linked("a", "b"), linked("c", "b")).history == [false, false])
        #expect(meet(linked("a", "b"), linked("b")).history == [false, true])
    }

    @Test("Never another profile, also with the same TorBox key")
    func other() {
        #expect(!meet(linked("a"), linked("b")).isAllowed)
        #expect(!meet(linked("a"), unlinked("k")).isAllowed)
        #expect(!meet(unlinked("k"), linked("a")).isAllowed)
    }

    @Test("Without a TV, the same TorBox key is enough, as before")
    func torBox() {
        #expect(meet(unlinked("k"), unlinked("k")) == (true, [true, true]))
        #expect(!meet(unlinked("k"), unlinked("other")).isAllowed)
        #expect(!meet(unlinked(""), unlinked("")).isAllowed)
    }

    @Test("The tags do not show the key, and are new each time")
    func tags() {
        let keys = linked("a-long-key")
        #expect(keys.tags("1") != keys.tags("2"))
        #expect(!keys.tags("1").joined().contains("a-long-key"))
    }
}
