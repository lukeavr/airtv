import SwiftUI

/// The TV in use as the screens see it: whether it is on, what it is playing, and moving videos to and from it. Several TVs can be paired, and
/// one of them is in use at a time.
@MainActor
@Observable
final class TVModel: PlaybackSource {
    static let shared = TVModel()

    enum Power { case unknown, checking, ready, on, off }

    /// How far a video has got on its way to the TV.
    enum Step: Equatable {
        case checking, waking, opening, loading
        /// The TV did not switch on in time.
        case stayedOff
        /// Another profile's video plays there, and this waits for the answer whether to replace it.
        case asking(String)
    }

    /// Every paired TV. The main one comes first.
    private(set) var allPaired: [PairedTV]
    private var usedID: String?
    /// The TV in use.
    var paired: PairedTV? { allPaired.first { $0.id == usedID } }
    private(set) var power = Power.unknown
    private(set) var state: Message.State?
    private(set) var isReconnecting = false
    private(set) var step: Step?
    /// One line about the last handoff, such as why it failed.
    var notice: String?
    private(set) var volume: Double?
    var showsRemote = false
    /// Asks for the code shown on the TV.
    private(set) var needsCode = false

    @ObservationIgnored private let connection = TVConnection()
    @ObservationIgnored private let remote = LGRemote()
    @ObservationIgnored private let appleRemote = AppleRemote()
    @ObservationIgnored private let app = AppModel.shared
    @ObservationIgnored private var stateRead = Date.now
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var reconnecting: Task<Void, Never>?
    @ObservationIgnored private var isRecognised = false
    @ObservationIgnored private var startingFile = ""
    @ObservationIgnored private var starting: CheckedContinuation<Result<Message.Started, TVError>, Never>?
    /// Waits for the answer whether to replace another profile's video.
    @ObservationIgnored private var replacing: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var loadTimes = LoadTimes()
    @ObservationIgnored private var volumeWanted: Double?
    @ObservationIgnored private var volumeChange = 0.0
    /// The volume the TV was last known to have, and when.
    @ObservationIgnored private var volumeSent: Double?
    @ObservationIgnored private var volumeRead = Date.distantPast
    @ObservationIgnored private var volumeWork: Task<Void, Never>?
    @ObservationIgnored private var pairingHost = (host: "", port: Int?.none, kind: String?.none)
    /// The connection belongs to a TV that is being added.
    @ObservationIgnored private var isPairing = false
    /// One check at a time, so that the launch check and a pull-to-refresh never open the connection twice.
    @ObservationIgnored private var checkingWork: Task<Void, Never>?
    /// An open that is still under way, so that two callers do not open the connection twice.
    @ObservationIgnored private var opening: Task<Void, Error>?
    /// The refresh asked for by the TV's Refresh button, so that repeated presses do not pile up.
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    private static let wakeSignals = [0.0, 3, 8]
    private static let wakeLimit = 45.0
    private static let openLimit = 15.0
    /// An Apple TV that was asleep needs longer to find its network again.
    private static let appleOpenLimit = 30.0
    private static let startLimit = 30.0
    /// The TV may ask Twitch twice, and try two ways to play the stream.
    private static let liveStartLimit = 60.0
    private static let readingAge = 0.1
    private static let volumeLife = 5.0

    private init() {
        let all = PairedTV.loadAll()
        allPaired = all
        usedID = Self.wanted(of: all)
        loadTimes = savedLoadTimes.load() ?? LoadTimes()
        connection.onMessage = { [weak self] type, data in self?.receive(type, data) }
        connection.onClose = { [weak self] reason in self?.dropped(reason) }
    }

    let sourceID = "tv"
    var name: String { paired?.name ?? "TV" }
    var isAppleTV: Bool { paired?.isAppleTV ?? false }
    var symbol: String { paired?.symbol ?? "tv" }
    /// The name of another profile whose video plays on the TV. What it is stays with that profile.
    var busy: String? { state?.busy }
    /// The TV has to know whose device this is before anything is shared with it.
    var needsProfile: Bool { paired?.needsProfile ?? false }

    /// Each kind of TV loads at its own speed.
    private var savedLoadTimes: SavedFile<LoadTimes> { SavedFile(isAppleTV ? "load-times-apple-tv" : "load-times") }

    // MARK: Several TVs

    /// The TV that this device connects to and syncs with, unless another one is chosen.
    var main: PairedTV? { allPaired.first }

    func setMain(_ id: String) {
        guard var tv = allPaired.first(where: { $0.id == id }), id != main?.id else { return }
        // It has not had any watch history from here, or not all of it.
        tv.synced = nil
        allPaired = [tv] + allPaired.filter { $0.id != id }
        PairedTV.save(allPaired)
        // A video on the other TV keeps its remote here.
        if isPlaying || step != nil {
            remember(choice: usedID)
            sendPositions()
            sendUpNext()
            sendLocal()
        } else {
            // Also when it is the one in use: a new connection makes the TV send its own history.
            remember(choice: nil)
            use(id)
            Task { await check() }
        }
    }

    /// Watch history and Continue Watching are kept in step with the main TV only.
    var isMain: Bool { usedID != nil && usedID == main?.id }

    /// Whether what the TV plays is this device's own watching.
    var isOwnVideo: Bool { isMain || paired?.sent?.contains(state?.file) == true }

    /// Uses this TV for now. What another one plays goes on there.
    func choose(_ id: String) {
        guard step == nil || step == .stayedOff, allPaired.contains(where: { $0.id == id }) else { return }
        remember(choice: id)
        guard id != usedID else { return }
        step = nil
        use(id)
        Task { await check() }
    }

    /// Remembers what was chosen by hand. The main TV needs no choice.
    private func remember(choice id: String?) {
        let choice = id == main?.id ? nil : id.map { TVChoice($0, isPlaying: isPlaying) }
        UserDefaults.standard.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.choiceKey)
    }

    private static let choiceKey = "tv-choice"
    private static func wanted(of all: [PairedTV]) -> String? {
        let choice = UserDefaults.standard.data(forKey: choiceKey).flatMap { try? JSONDecoder().decode(TVChoice.self, from: $0) }
        return TVChoice.inUse(choice, of: all.map(\.id))
    }

    private func use(_ id: String?) {
        leave()
        usedID = id
        loadTimes = savedLoadTimes.load() ?? LoadTimes()
    }

    /// Call when the app leaves the screen. The choice then lasts a while longer.
    func left() { remember(choice: usedID) }

    /// Closes everything that belongs to the TV in use.
    private func leave() {
        isRecognised = false
        reconnecting?.cancel()
        checkingWork?.cancel()
        opening?.cancel()
        sendingLibrary?.cancel()
        (reconnecting, checkingWork, opening, isReconnecting) = (nil, nil, nil, false)
        connection.close()
        remote.close()
        appleRemote.close()
        (state, power, showsRemote, notice) = (nil, .unknown, false, nil)
        (volume, volumeWanted, volumeSent, volumeChange, volumeRead) = (nil, nil, nil, 0, .distantPast)
        TVControls.shared.update()
    }

    /// The position at this moment. The TV sends it once a second.
    var livePosition: Double {
        guard let state else { return 0 }
        return state.status == "playing" ? min(state.duration, state.position + Date.now.timeIntervalSince(stateRead)) : state.position
    }

    // MARK: Is the TV on?

    /// Connects when AirTV is already open on the TV, and reads what is playing so that the TV bar can show.
    /// It never wakes the TV or opens AirTV on it. A check that is already running is waited for.
    func check() async {
        guard paired != nil, step == nil, !isPairing else { return }
        if let checkingWork { return await checkingWork.value }
        let task = Task { await look() }
        checkingWork = task
        await task.value
        if checkingWork == task { checkingWork = nil }
    }

    private func look() async {
        // A dropped connection is being opened again already; it reads the state as soon as it gets through.
        guard reconnecting == nil else { return }
        // Already introduced: the TV's own messages keep the state current, so it is simply ready. If the connection
        // closed without the usual reconnect, open it again (never waking anything) and read the state anew.
        if isRecognised, connection.isOpen { return power = .ready }
        if isRecognised { isRecognised = false }
        power = .checking
        let id = paired?.id
        let on = await isOn()
        // Another TV was chosen meanwhile.
        guard paired?.id == id, !isPairing else { return }
        // A handoff can have started while the TV was being looked for; it owns the connection then.
        guard step == nil else {
            if power == .checking { power = .unknown }
            return
        }
        power = on ? .on : .off
        guard on else {
            // The TV did not answer, so what it showed before is out of date.
            if state != nil {
                state = nil
                TVControls.shared.update()
            }
            if showsRemote, starting == nil {
                showsRemote = false
                TVControls.shared.update()
            }
            return
        }
        let welcome = try? await recognise()
        guard paired?.id == id else { return }
        if let welcome {
            power = welcome.appOpen ? .ready : .on
        } else if !isRecognised, state != nil {
            state = nil
            TVControls.shared.update()
        }
    }

    private func isOn() async -> Bool {
        if isAppleTV {
            if await findHost() != nil { return true }
            // AirTV answers only while it is on screen there. The Apple TV itself can tell more, once that is set up.
            do { try await connectAppleRemote() } catch { return false }
            return await appleRemote.isAwake() != false
        }
        guard let host = await findHost() else { return false }
        guard Keychain.data("lg") != nil else { return true }
        do {
            try await remote.connect(host: host)
            let state = try await remote.powerState()
            return !["Standby", "Suspend", "Power Off"].contains { state.contains($0) }
        } catch {
            // Some TVs do not share their power state. One that answers counts as on.
            return true
        }
    }

    /// The saved address if the TV answers there, or its new one if it can be found by name.
    private func findHost() async -> String? {
        guard let paired else { return nil }
        if let host = paired.host, await TVProbe.answers(at: host, port: paired.isAppleTV ? paired.port ?? TVConnection.ports.lowerBound : TVProbe.lg) { return host }
        let finder = TVFinder()
        finder.start()
        defer { finder.stop() }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(250))
            let same = finder.found.filter { $0.kind == paired.kind }
            guard let found = same.first(where: { $0.name == paired.name }) ?? (same.count == 1 ? same.first : nil),
                  let address = await TVFinder.address(of: found.endpoint) else { continue }
            guard self.paired?.id == paired.id else { return nil }
            remember { ($0.host, $0.port) = (address.host, address.port) }
            return address.host
        }
        return nil
    }

    private func remember(_ change: (inout PairedTV) -> Void) {
        guard let index = allPaired.firstIndex(where: { $0.id == usedID }) else { return }
        var tv = allPaired[index]
        change(&tv)
        guard tv != allPaired[index] else { return }
        allPaired[index] = tv
        PairedTV.save(allPaired)
    }

    /// Opens AirTV's own connection and introduces this device.
    @discardableResult
    private func recognise() async throws -> Message.Welcome {
        guard !isPairing, let paired, let host = paired.host else { throw TVError.noAnswer }
        if !connection.isOpen {
            if let opening {
                try await opening.value
            } else {
                let task = Task { try await connection.open(host: host, port: nil, fingerprint: paired.fingerprint) }
                opening = task
                defer { opening = nil }
                try await task.value
            }
        }
        // Never introduces this device to another TV than the one the secret belongs to.
        guard connection.fingerprint == paired.fingerprint else {
            connection.close()
            throw TVError.closed
        }
        let welcome = try await connection.hello(deviceId: Self.deviceId, secret: paired.secret)
        guard self.paired?.id == paired.id else { throw TVError.closed }
        if !isRecognised { connected(welcome) }
        return welcome
    }

    /// When the look on the TV was changed. Nil until the TV has said so, and for a TV that is too old.
    @ObservationIgnored private var lookOnTV: Double?
    @ObservationIgnored private var libraryOnTV: String?
    @ObservationIgnored private var sendingLibrary: Task<Void, Never>?

    private func connected(_ welcome: Message.Welcome) {
        isReconnecting = false
        read(welcome.state)
        remember {
            ($0.name, $0.trakt, $0.kind, $0.app) = (welcome.tvName, welcome.trakt, welcome.kind, welcome.app)
            // The first profile has everything from before there were profiles, so nothing starts again when the TV gets them.
            let isOther = $0.profiles != nil && $0.profile?.id != welcome.profile?.id
            if welcome.isEmpty == true || isOther { $0.synced = nil }
            ($0.profiles, $0.profile, $0.group) = (welcome.profiles, welcome.profile, welcome.group)
        }
        // Whose device this is comes first. Until then, the TV is not told anything, so nobody's history ends up with someone else's.
        guard !needsProfile else { return log("connected without a profile, app \(welcome.appVersion)") }
        isRecognised = true
        sendPositions()
        sendUpNext()
        sendLocal()
        if !welcome.hasKey || paired?.needsKey == true { sendKey() }
        sharesAddons = welcome.sharesAddons == true
        // A TV from before addons were shared gets the list of this device when they differ.
        if sharesAddons || StremioStore.shared.isReady && !Self.sameAddons(welcome.stremio ?? [], StremioStore.shared.forTV) { sendAddons(StremioStore.shared.shared) }
        lookOnTV = welcome.look
        sendLook()
        sendOnline()
        libraryOnTV = welcome.library
        choicesOnTV = nil
        sendChoices()
        libraryChanged()
        if let state, state.status == "playing", let file = state.file { finishStart(file: file, position: state.position) }
        log("connected, app \(welcome.appVersion)")
    }

    /// Sends what has changed here since the last time. The TV takes 500 records in one message.
    func sendPositions() {
        guard isRecognised, isMain else { return }
        let now = TVConnection.now
        let changed = app.positions.changed(since: paired?.synced ?? 0)
        for start in stride(from: 0, to: changed.count, by: 500) {
            connection.send("positions", Message.Positions(records: Array(changed[start..<min(start + 500, changed.count)])))
        }
        remember { $0.synced = now }
    }

    /// Records from Trakt can be older than what was sent last, so everything is sent once more. The TV keeps the newest of each.
    func sendAllPositions() {
        // The TVs that are not in use get them the next time they are.
        for index in allPaired.indices { allPaired[index].synced = nil }
        PairedTV.save(allPaired)
        sendPositions()
    }

    /// Sends Trakt's Up Next, so that the TV shows the same Continue Watching.
    func sendUpNext() {
        guard isRecognised, isMain, app.upNext.read > 0 else { return }
        connection.send("upnext", app.upNext)
    }

    /// Sends the whole local library. The TV takes what is new to it, and sends its own in the same way when this device connects.
    private func sendLocal() { sendLocal(LocalStore.shared.library.all) }

    /// Sends what was added to the local library or removed from it. It is shared with the main TV only.
    func sendLocal(_ entries: [LocalEntry]) {
        guard isRecognised, isMain else { return }
        for start in stride(from: 0, to: entries.count, by: LocalLibrary.messageSize) {
            connection.send("local", LocalLibrary.Message(entries: Array(entries[start..<min(start + LocalLibrary.messageSize, entries.count)])))
        }
    }

    /// Sends the library when the TV has another one. The TV keeps it, and then works by itself.
    func libraryChanged() {
        sendingLibrary?.cancel()
        let titles = TitleStore.shared
        // A device without a key for The Movie Database does not replace a library that has pictures.
        guard isRecognised, let libraryOnTV, titles.isReady, titles.waiting == 0, !titles.key.isEmpty || libraryOnTV.isEmpty else { return }
        let (catalogue, library, key, isAppleTV) = (titles.catalogue, app.library, titles.key, isAppleTV)
        guard !catalogue.cards.isEmpty else { return }
        sendingLibrary = Task {
            let made = await Task.detached(priority: .utility) { LibraryForTV(catalogue, library, movieKey: key) }.value
            guard !Task.isCancelled, isRecognised, made.version != self.libraryOnTV else { return }
            if isAppleTV {
                // It reads TorBox and arranges the library by itself, so it needs only what was looked up here.
                for part in titles.forAppleTV(version: made.version) { connection.send("matches", part) }
            } else {
                for part in made.parts { connection.send("library", part) }
            }
            self.libraryOnTV = made.version
            log("library sent, \(catalogue.cards.count) titles in \(made.parts.count) parts")
        }
    }

    @ObservationIgnored private var choicesOnTV: Message.Choices?

    /// An Apple TV chooses tracks by itself, in the languages chosen here.
    func sendChoices() {
        let settings = app.settings
        let choices = Message.Choices(audioLanguage: settings.audioLanguage, subtitleLanguage: settings.subtitleLanguage, showHidden: settings.showHidden)
        guard isRecognised, isAppleTV, choices != choicesOnTV else { return }
        choicesOnTV = choices
        connection.send("choices", choices)
    }

    /// Sends the accent and wallpaper when they are newer than what the TV has.
    func sendLook() {
        guard isRecognised, let lookOnTV, Appearance.shared.changed > lookOnTV else { return }
        self.lookOnTV = Appearance.shared.changed
        connection.send("look.set", Appearance.shared.forTV)
    }

    /// Tells the TV whether to show YouTube and Twitch. The TV keeps the newest choice, and a device that never chose sends nothing.
    func sendOnline() {
        let settings = app.settings
        // Before 0.35, only a change to YouTube had a time.
        guard isRecognised, settings.onlineChanged > 0 || settings.twitch else { return }
        connection.send("online.set", Message.Online(
            youTube: settings.youTube, twitch: settings.twitch, twitchClient: settings.twitchClientID.isEmpty ? nil : settings.twitchClientID, changed: max(1, settings.onlineChanged)
        ))
    }

    func sendKey() {
        connection.send("key.set", Message.KeySet(torboxKey: app.key))
        remember { $0.needsKey = nil }
    }

    /// A key came from a file. The TVs that are not connected now get it the next time they are.
    func keyImported() {
        for index in allPaired.indices { allPaired[index].needsKey = true }
        PairedTV.save(allPaired)
        if isRecognised { sendKey() }
    }

    @ObservationIgnored private var sharesAddons = false

    /// Whether the TV has the same addons, in the same order, with the same names.
    private static func sameAddons(_ onTV: [Message.StremioEntry], _ here: [(address: String, name: String)]) -> Bool {
        guard onTV.count == here.count else { return false }
        return zip(onTV, here).allSatisfy { pair in pair.0.address == pair.1.address && pair.0.name == pair.1.name }
    }

    /// Sends which Stremio addons were added or removed, so that the TV can look titles up by itself and tells the other devices. Every TV
    /// gets them, but only those of the main TV come back.
    func sendAddons(_ entries: [AddonEntry]) {
        guard isRecognised, !entries.isEmpty else { return }
        if sharesAddons { return connection.send("addons", AddonList.Message(entries: entries)) }
        let addons = StremioStore.shared.forTV.map { Message.StremioEntry(address: $0.address, name: $0.name) }
        connection.send("stremio.set", Message.StremioSet(addons: addons))
    }

    /// Signs the TV in to Trakt, or out without tokens.
    func setTrakt(_ tokens: TraktTokens?, clientID: String) {
        connection.send("trakt.set", tokens.map {
            Message.TraktSet(clientId: clientID, access: $0.access, refresh: $0.refresh, expiresIn: $0.expires.timeIntervalSinceNow)
        } ?? Message.TraktSet())
    }

    // MARK: Losing the connection

    /// The TV keeps playing without this device, so the connection is simply opened again.
    private func dropped(_ reason: String) {
        let wasRecognised = isRecognised
        isRecognised = false
        // It was open only to choose a profile.
        if !wasRecognised, needsProfile, step == nil { power = .unknown }
        guard wasRecognised, step == nil || starting != nil else { return }
        log("connection dropped (\(reason))")
        guard isPlaying || starting != nil else { return power = .unknown }
        reconnect()
    }

    private func reconnect() {
        guard reconnecting == nil else { return }
        isReconnecting = true
        reconnecting = Task {
            for delay in [1, 2, 4] + Array(repeating: 8, count: 40) {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled || isRecognised { break }
                if (try? await recognise()) != nil { break }
            }
            // Whoever cancelled this goes on by itself, perhaps with another TV.
            if Task.isCancelled { return }
            reconnecting = nil
            isReconnecting = false
            if !isRecognised {
                state = nil
                power = .unknown
                TVControls.shared.update()
            }
        }
    }

    /// Call when the app comes back on screen.
    func returned() {
        guard paired != nil, step == nil, !isPairing else { return }
        // After a while away, this device goes back to its main TV.
        if let wanted = Self.wanted(of: allPaired), wanted != usedID { use(wanted) }
        if isPlaying || showsRemote {
            guard !connection.isOpen else { return }
            reconnecting?.cancel()
            reconnecting = nil
            Task { if (try? await recognise()) == nil { reconnect() } }
        } else if !connection.isOpen {
            // The TV can have started playing while this device was away, so look without waking it.
            Task { await check() }
        }
    }

    // MARK: Handing a video over

    func text(for step: Step) -> String {
        switch step {
        case .checking: "Looking for \(name)"
        case .waking: "Waking \(name)"
        case .opening: "Opening AirTV on \(name)"
        case .loading: "Starting on \(name)"
        case .stayedOff: "\(name) did not switch on"
        case .asking(let other): "\(other) is watching on \(name). Play this instead?"
        }
    }

    func handOff(_ session: PlayerSession) {
        guard step == nil || step == .stayedOff else { return }
        notice = nil
        step = .checking
        work = Task { await carry(session) }
    }

    /// Hands over a live channel. The TV asks Twitch for the stream itself, and starts at its own live moment.
    func handOff(_ session: LiveSession) {
        guard step == nil || step == .stayedOff else { return }
        notice = nil
        step = .checking
        work = Task { await carry { try await self.move(session) } }
    }

    /// Puts a live channel on a TV that is already playing something. If that does not work, or is cancelled, it plays here.
    func replace(with session: LiveSession) {
        notice = nil
        step = .loading
        work = Task {
            await carry { try await self.move(session) }
            if !session.isOnTV, !session.isClosed { session.playHere() }
        }
    }

    private func carry(_ session: PlayerSession) async { await carry { try await self.move(session) } }

    private func carry(_ moving: () async throws -> Void) async {
        do {
            try await moving()
        } catch is CancellationError {
            // Cancelled by hand.
        } catch let refusal as HandoffPlan.Refusal {
            notice = refusal.text
        } catch {
            if step == .stayedOff { return }
            notice = Self.explain(error, name)
            log("handoff failed, \((error as? TVError)?.summary ?? "unknown")")
        }
        step = nil
    }

    /// Puts another video on a TV that is already playing one. This device opens it, without playing it, to find its tracks.
    /// The TV plays the old video until then. If the new one cannot go to the TV, or this is cancelled, it plays here.
    func replace(with session: PlayerSession) {
        notice = nil
        step = .loading
        work = Task {
            while session.phase == .opening, !session.isClosed, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            if session.phase == .playing, !session.isClosed, !Task.isCancelled { await carry(session) } else if !Task.isCancelled { step = nil }
            if session.isOnTV { return }
            Task {
                while session.phase == .opening, !session.isClosed { try? await Task.sleep(for: .milliseconds(50)) }
                if session.phase == .playing, !session.isClosed { PlayerModel.shared.play() }
            }
        }
    }

    func cancelHandoff() {
        if starting != nil { control("stop") }
        work?.cancel()
        replacing?.resume(returning: false)
        replacing = nil
        starting?.resume(returning: .failure(.closed))
        starting = nil
        step = nil
    }

    private func move(_ session: PlayerSession) async throws {
        let player = PlayerModel.shared
        let isAppleTV = isAppleTV
        _ = try session.plan(forAppleTV: isAppleTV)
        let begun = Date.now
        let woken = try await openTV()
        step = .loading
        // The iPad has kept playing, and the tracks may have changed meanwhile.
        let plan = try session.plan(forAppleTV: isAppleTV)
        var started: Message.Started?
        var replaces = false
        while started == nil {
            let isMoving = player.isPlaying
            let lead = isMoving ? loadTimes.lead(woken: woken) : 0
            let seeks = session.jumps
            guard var handoff = try await session.handoff(plan, lead: lead, forAppleTV: isAppleTV) else { throw CancellationError() }
            if replaces { handoff.replaces = true }
            if isMoving { handoff.playAt = TVConnection.now + lead * 1000 + connection.clockDifference }
            startingFile = handoff.file
            connection.send("handoff", handoff)
            if !isMain {
                remember {
                    var sent = $0.sent ?? SentVideos()
                    sent.add(handoff.file)
                    $0.sent = sent
                }
            }
            // After a skip, the video is sent again for the new place.
            do {
                started = try await waitForStart(limit: max(Self.startLimit, lead + 25)) { session.jumps != seeks || player.isPlaying != isMoving }
            } catch TVError.refused("busy") where !replaces {
                // This device plays on until there is an answer, so the video is sent again for the place where it is then.
                try await askToReplace()
                replaces = true
            }
        }
        guard let started else { return }
        let gap = started.position - player.livePosition
        if let time = started.loadTime {
            loadTimes.add(time, woken: woken)
            savedLoadTimes.save(loadTimes)
        }
        log("started \(seconds(Date.now.timeIntervalSince(begun))) after the tap, loaded in \(seconds(started.loadTime ?? 0)), "
            + "\(seconds(abs(gap))) \(gap >= 0 ? "ahead" : "behind")\(woken ? ", after waking" : "")")
        notice = plan.notices.isEmpty ? nil : plan.notices.joined(separator: " ")
        power = .ready
        let (place, left) = (player.livePosition, Date.now)
        session.movedToTV()
        YouTubeOnTV.shared.leftScreen()
        showsRemote = true
        Task {
            try? await Task.sleep(for: .seconds(5))
            guard state?.status == "playing" else { return }
            log("5 s later, " + Self.difference(livePosition - place - Date.now.timeIntervalSince(left)))
        }
    }

    /// Switches the TV on when it is off, and opens AirTV there. Returns whether it had to be woken.
    private func openTV() async throws -> Bool {
        var woken = false
        if isAppleTV {
            woken = try await openAppleTV()
        } else {
            if !isRecognised, await !isOn() {
                woken = true
                try await wake()
            }
            try Task.checkCancellation()
            step = .opening
            try await openApp()
        }
        try Task.checkCancellation()
        return woken
    }

    private func move(_ session: LiveSession) async throws {
        let begun = Date.now
        let woken = try await openTV()
        step = .loading
        var handoff = Message.Handoff(
            file: session.channel.file, link: "", title: session.channel.name, folder: "Twitch", position: 0, duration: 0, deviceName: ThisDevice.name
        )
        startingFile = handoff.file
        connection.send("handoff", handoff)
        do {
            guard try await waitForStart(limit: Self.liveStartLimit, changed: { false }) != nil else { return }
        } catch TVError.refused("busy") {
            try await askToReplace()
            handoff.replaces = true
            connection.send("handoff", handoff)
            guard try await waitForStart(limit: Self.liveStartLimit, changed: { false }) != nil else { return }
        }
        log("live channel started \(seconds(Date.now.timeIntervalSince(begun))) after the tap\(woken ? ", after waking" : "")")
        power = .ready
        session.movedToTV()
        YouTubeOnTV.shared.leftScreen()
        showsRemote = true
    }

    /// Another profile is watching. Goes on when its video may be replaced, and ends the handoff otherwise.
    private func askToReplace() async throws {
        step = .asking(busy ?? "Someone else")
        let isAllowed = await withCheckedContinuation { replacing = $0 }
        try Task.checkCancellation()
        guard isAllowed else { throw CancellationError() }
        step = .loading
        // The connection can have been lost meanwhile.
        if !isRecognised { try await recognise() }
    }

    /// The answer to `Step.asking`.
    func replaceOther() {
        replacing?.resume(returning: true)
        replacing = nil
    }

    private static func difference(_ gap: Double) -> String { "\(seconds(abs(gap))) \(gap >= 0 ? "ahead" : "behind")" }

    /// Opens AirTV on the TV if it is not on screen, and waits until it is.
    private func openApp() async throws {
        if let welcome = try? await recognise(), welcome.appOpen { return }
        guard let host = await findHost() else { throw TVError.noAnswer }
        try await remote.connect(host: host)
        try await remote.launchAirTV(handover: true)
        let end = Date.now.addingTimeInterval(Self.openLimit)
        var failure: Error = TVError.noAnswer
        while Date.now < end {
            try Task.checkCancellation()
            do {
                if try await recognise().appOpen { return }
            } catch {
                failure = error
                if case TVError.identityChanged = error { throw error }
                if case TVError.refused = error { throw error }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw failure
    }

    // MARK: Opening an Apple TV

    /// Switches the Apple TV on and opens AirTV there, when it is not open yet. Returns whether it had to be woken.
    private func openAppleTV() async throws -> Bool {
        if await findHost() != nil, let welcome = try? await recognise(), welcome.appOpen { return false }
        guard paired?.remoteKey != nil else { throw TVError.refused("notOpen") }
        step = .waking
        try await connectAppleRemote()
        let slept = await appleRemote.isAwake() == false
        try await appleRemote.wake()
        try Task.checkCancellation()
        step = .opening
        try await appleRemote.launch(paired?.app ?? "")
        let end = Date.now.addingTimeInterval(Self.appleOpenLimit)
        var failure: Error = TVError.noAnswer
        while Date.now < end {
            try Task.checkCancellation()
            do {
                if await findHost() != nil, try await recognise().appOpen { return slept }
            } catch {
                failure = error
                if case TVError.identityChanged = error { throw error }
                if case TVError.refused = error { throw error }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw failure
    }

    private func connectAppleRemote() async throws {
        guard let paired, let key = paired.remoteKey, let name = paired.remoteName else { throw TVError.refused("notOpen") }
        try await appleRemote.connect(name, key: key, as: UIDevice.current.name)
    }

    /// Asks the Apple TV to show its own code, so that this device may switch it on from then on.
    func startOpeningSetup() async throws {
        guard let host = await findHost() else { throw TVError.refused("notOpen") }
        guard let name = await AppleRemote.name(at: host) else { throw TVError.refused("noRemote") }
        try await appleRemote.startPairing(name)
        remember { $0.remoteName = name }
    }

    func finishOpeningSetup(code: String) async throws {
        let key = try await appleRemote.finishPairing(code: code, as: UIDevice.current.name)
        remember { $0.remoteKey = key }
        log("may open the Apple TV")
    }

    func cancelOpeningSetup() { if !appleRemote.isOpen { appleRemote.close() } }

    func forgetOpening() {
        appleRemote.close()
        volume = nil
        remember { ($0.remoteName, $0.remoteKey) = (nil, nil) }
    }

    /// Tries it from Settings. Returns what went wrong, or nil.
    func testOpening() async -> String? {
        guard step == nil else { return nil }
        step = .checking
        defer { step = nil }
        do {
            _ = try await openAppleTV()
            power = .ready
            return nil
        } catch {
            log("could not open the Apple TV, \((error as? TVError)?.summary ?? "pairing")")
            return Self.explain(error, name, isPlayingHere: false)
        }
    }

    // MARK: YouTube

    /// Switches the TV on when it is off, and stops what AirTV plays there.
    func makeWayForYouTube() async throws {
        if step == .stayedOff { step = nil }
        guard step == nil else { throw TVError.noAnswer }
        if isPlaying { stop() }
        // `openYouTube` wakes an Apple TV itself.
        guard !isAppleTV, !isRecognised else { return }
        step = .checking
        defer { step = nil }
        if await !isOn() { try await wake() }
    }

    /// Opens YouTube's own app on the TV, at a video. Returns what went wrong, or nil. The TV has to be on.
    func openYouTube(_ video: YouTubeVideo) async -> String? {
        if let busy { return "\(busy) is watching on \(name)." }
        do {
            try await openRemote()
            if isAppleTV {
                try await appleRemote.wake()
                try await appleRemote.openLink("youtube://www.youtube.com/watch?v=\(video.id)" + (video.start > 0 ? "&t=\(video.start)" : ""))
            } else {
                try await remote.launchYouTube(video)
            }
            log("opened YouTube")
            return nil
        } catch {
            log("could not open YouTube, \((error as? TVError)?.summary ?? "pairing")")
            if case TVError.refused("notOpen") = error { return "Set up “Switch on and open from here” first, in Settings, under TV." }
            return "YouTube did not open on \(name)."
        }
    }

    /// Returns nil when `changed` says that the video has to be sent again.
    private func waitForStart(limit: Double, changed: @escaping () -> Bool) async throws -> Message.Started? {
        var again = false
        let watcher = Task {
            let end = Date.now.addingTimeInterval(limit)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                again = changed()
                if again || Date.now > end { return finish(.failure(.noAnswer)) }
            }
        }
        defer { watcher.cancel() }
        let result = await withCheckedContinuation { starting = $0 }
        try Task.checkCancellation()
        if again { return nil }
        switch result {
        case .success(let started): return started
        case .failure(let error):
            control("stop")
            throw error
        }
    }

    private func finish(_ result: Result<Message.Started, TVError>) {
        starting?.resume(returning: result)
        starting = nil
    }

    /// After a dropped connection, the TV's state shows whether the video has started.
    private func finishStart(file: String, position: Double) {
        guard starting != nil, file == startingFile else { return }
        guard TwitchChannel(file: file) != nil || abs(position - PlayerModel.shared.livePosition) < 10 else { return }
        finish(.success(Message.Started(file: file, position: position, loadTime: nil)))
    }

    // MARK: Waking

    /// Runs the wake shortcut through its automation, until the TV answers. The video plays on.
    private func wake() async throws {
        step = .waking
        let canNotify = await WakeNotification.shared.requestPermission()
        let begun = Date.now
        var sent = 0
        if !canNotify { openShortcut() }
        while Date.now.timeIntervalSince(begun) < Self.wakeLimit {
            let elapsed = Date.now.timeIntervalSince(begun)
            if canNotify, sent < Self.wakeSignals.count, elapsed >= Self.wakeSignals[sent] {
                sent += 1
                _ = await WakeNotification.shared.send(.silent)
            }
            if await isOn() {
                log("woke after \(seconds(Date.now.timeIntervalSince(begun))), \(sent) signals")
                return
            }
            try await Task.sleep(for: .seconds(1))
        }
        log("did not wake, \(sent) signals")
        step = .stayedOff
        throw TVError.noAnswer
    }

    /// The backup method, which shows Shortcuts for a moment.
    @discardableResult
    func openShortcut() -> Bool {
        let name = app.settings.wakeShortcut
        guard !name.isEmpty else { return false }
        var link = URLComponents()
        (link.scheme, link.host, link.path) = ("shortcuts", "x-callback-url", "/run-shortcut")
        link.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "x-success", value: "airtv://wake/done"),
            URLQueryItem(name: "x-cancel", value: "airtv://wake/cancelled"),
            URLQueryItem(name: "x-error", value: "airtv://wake/failed"),
        ]
        guard let url = link.url else { return false }
        UIApplication.shared.open(url)
        return true
    }

    /// Switches the TV on from Settings. Returns whether it answered.
    func testWaking() async -> Bool {
        guard step == nil else { return false }
        defer { step = nil }
        do { try await wake() } catch { return false }
        return true
    }

    // MARK: The remote

    func control(_ action: String, _ value: Message.Control.Value?) {
        connection.send("control", Message.Control(action: action, value: value))
        // Shown at once, and corrected by the TV's next message.
        switch (action, value) {
        case ("play", _): change { $0.status = "playing" }
        case ("pause", _): change { $0.status = "paused" }
        case ("seek", .number(let position)?): change { $0.position = position }
        case ("audio", .number(let track)?): change { $0.audio = Int(track) }
        case ("subtitle", .text(let track)?): change { $0.subtitle = track }
        default: break
        }
    }

    func seek(to position: Double) {
        guard channel == nil else { return }
        control("seek", .number(min(max(0, position), max(0, (state?.duration ?? 0) - 1))))
    }

    func stop(moved: Bool) {
        control("stop", moved ? .text("moved") : nil)
        showsRemote = false
        state = nil
        TVControls.shared.update()
    }

    private func change(_ edit: (inout Message.State) -> Void) {
        guard var state else { return }
        state.position = livePosition
        edit(&state)
        read(state)
    }

    func loadVolume() async {
        do { try await openRemote() } catch { return }
        volume = try? await readVolume()
        (volumeSent, volumeRead) = (volume, .now)
    }

    func setVolume(_ level: Double) {
        volume = level
        (volumeWanted, volumeChange) = (level, 0)
        sendVolume()
    }

    /// How far one press of a volume button moves it, from 0 to 100.
    private static let volumeStep = 2.0

    func changeVolume(presses: Int) {
        let change = Double(presses) * Self.volumeStep
        volumeChange += change
        // Shown at once, and corrected when the TV answers.
        volume = volume.map { min(100, max(0, $0 + change)) }
        sendVolume()
    }

    /// Sends one change at a time. Presses that come in meanwhile go together in the next one.
    private func sendVolume() {
        guard volumeWork == nil else { return }
        volumeWork = Task {
            while volumeWanted != nil || volumeChange != 0 {
                let (wanted, change) = (volumeWanted, volumeChange)
                (volumeWanted, volumeChange) = (nil, 0)
                do {
                    try await applyVolume(wanted, change)
                } catch TVError.refused(let code) {
                    log("volume refused (\(code))")
                } catch {
                    // The TV ends this connection when it is quiet for long, and that is noticed only now.
                    remote.close()
                    appleRemote.close()
                    do { try await applyVolume(wanted, change) } catch { log("volume not changed") }
                }
            }
            volumeWork = nil
        }
    }

    private func applyVolume(_ wanted: Double?, _ change: Double) async throws {
        try await openRemote()
        var level = wanted
        if change != 0 {
            // The TV's own remote can have changed it meanwhile.
            if level == nil, Date.now.timeIntervalSince(volumeRead) < Self.volumeLife { level = volumeSent }
            if level == nil { level = try await readVolume() }
            guard let known = level else {
                // Some sound systems do not share their volume, and only take steps.
                return try await isAppleTV ? appleRemote.stepVolume(up: change > 0) : remote.stepVolume(up: change > 0)
            }
            level = min(100, max(0, known + change))
        }
        guard let level else { return }
        if isAppleTV { try await appleRemote.setVolume(level) } else { try await remote.setVolume(Int(level.rounded())) }
        (volumeSent, volumeRead) = (level, .now)
        if volumeWanted == nil, volumeChange == 0 { volume = level }
    }

    private func readVolume() async throws -> Double? {
        if isAppleTV { try await appleRemote.volume() } else { try await remote.volume() }
    }

    private func openRemote() async throws {
        if isAppleTV { return try await connectAppleRemote() }
        guard !remote.isOpen else { return }
        guard let host = paired?.host else { throw TVError.noAnswer }
        try await remote.connect(host: host)
    }

    // MARK: Pairing

    func pair(with found: TVFinder.Found) async throws {
        guard let address = await TVFinder.address(of: found.endpoint) else { throw TVError.noAnswer }
        try await pair(host: address.host, port: address.port, kind: found.kind)
    }

    /// Connects to a TV by its address alone. An LG TV answers on its remote control port.
    func pair(host: String) async throws {
        try await pair(host: host, port: nil, kind: await TVProbe.answers(at: host) ? nil : PairedTV.appleTV)
    }

    /// Connects to the TV and asks it to show a code.
    private func pair(host: String, port: Int?, kind: String?) async throws {
        leave()
        isPairing = true
        pairingHost = (host, port, kind)
        if kind != PairedTV.appleTV {
            // LG's own question appears on the TV here. Without it, the TV cannot be opened from this device later.
            try await remote.connect(host: host)
            try await remote.launchAirTV()
        }
        var failure: Error = TVError.noAnswer
        for _ in 0..<15 {
            do {
                if !connection.isOpen { try await connection.open(host: host, port: port, fingerprint: nil) }
                connection.send("pair.start", Message.PairStart(deviceId: Self.deviceId, deviceName: UIDevice.current.name))
                needsCode = true
                // The TV refuses while its app is still opening.
                try await Task.sleep(for: .seconds(1))
                if needsCode { return }
            } catch {
                failure = error
                try await Task.sleep(for: .seconds(1))
            }
        }
        throw failure
    }

    func finishPairing(code: String) async throws {
        let done: Message.PairDone = try await connection.request("pair.code", Message.PairCode(code: code))
        let tv = PairedTV(
            id: done.tvId, name: done.tvName, secret: done.secret, fingerprint: connection.fingerprint, host: pairingHost.host, port: pairingHost.port,
            kind: pairingHost.kind, profiles: done.profiles, profile: done.profile, group: done.group
        )
        // A TV that is paired again keeps its place. The first one is the main TV.
        if let index = allPaired.firstIndex(where: { $0.id == tv.id }) { allPaired[index] = tv } else { allPaired.append(tv) }
        PairedTV.save(allPaired)
        usedID = tv.id
        remember(choice: tv.id)
        loadTimes = savedLoadTimes.load() ?? LoadTimes()
        (needsCode, isPairing) = (false, false)
        if !needsProfile { sendKey() }
        try await recognise()
        power = .ready
        log("paired")
    }

    /// Links this device to a profile of the TV in use, or to a new one with this name. The TV has to be on, with AirTV open.
    func chooseProfile(id: String?, name: String?) async throws {
        if isAppleTV, !connection.isOpen { _ = await findHost() }
        try await recognise()
        let done: Message.ProfileDone = try await connection.request("profile.set", Message.ProfileSet(id: id, name: name))
        sendingLibrary?.cancel()
        // The TV ends this connection, because whatever is still on its way belongs to the old profile.
        isRecognised = false
        connection.close()
        // Everything goes to the new profile once. The key that other devices are recognised with comes with the next connection.
        remember { ($0.profile, $0.group, $0.synced, $0.sent, $0.trakt) = (done.profile, nil, nil, nil, nil) }
        state = nil
        showsRemote = false
        TVControls.shared.update()
        try await recognise()
        power = .ready
        log("chose a profile")
    }

    func cancelPairing() {
        needsCode = false
        guard isPairing else { return }
        isPairing = false
        connection.close()
        remote.close()
        Task { await check() }
    }

    func rename(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        connection.send("tv.rename", Message.Rename(tvName: name))
        remember { $0.name = name }
    }

    /// Forgets the TV in use, and goes on with the main one. When that was the main one, the next takes its place.
    func forget() {
        if isRecognised { connection.send("device.forget", Message.Empty()) }
        allPaired.removeAll { $0.id == usedID }
        PairedTV.save(allPaired)
        use(main?.id)
        remember(choice: usedID)
        Task { await check() }
    }

    func forgetAll() {
        YouTubeOnTV.shared.forgetAll()
        if isRecognised { connection.send("device.forget", Message.Empty()) }
        allPaired = []
        PairedTV.save([])
        use(nil)
        remember(choice: nil)
    }

    // MARK: Messages from the TV

    private func receive(_ type: String, _ data: Data) {
        switch type {
        case "state":
            guard let new = TVConnection.body(Message.State.self, data) else { return }
            let (wasPlaying, old) = (isPlaying, state?.file)
            read(new)
            if !isMain { remember { $0.sent?.follow(from: old, to: new.file) } }
            if isPlaying { TraktStore.shared.watch() } else if wasPlaying { TraktStore.shared.sync(after: paired?.trakt == true ? 15 : 5) }
            if new.status == "idle", showsRemote, starting == nil { showsRemote = false }
        case "started":
            // The video that is being replaced can still report too.
            if let body = TVConnection.body(Message.Started.self, data), body.file == startingFile { finish(.success(body)) }
        case "failed":
            let body = TVConnection.body(Message.Failed.self, data)
            if body == nil || body?.file == startingFile { finish(.failure(.refused(body?.reason ?? "unknown"))) }
        case "positions":
            guard var records = TVConnection.body(Message.Positions.self, data)?.records else { return }
            if !isMain { records.removeAll { paired?.sent?.contains($0.file) != true } }
            if app.merge(records), !isPlaying { TraktStore.shared.sync(after: 10) }
        case "upnext":
            // From another iPad or iPhone, or a show removed from Continue Watching on the TV.
            if isMain, let list = TVConnection.body(UpNextList.self, data) { app.merge(list) }
        case "local":
            if isMain, let body = TVConnection.body(LocalLibrary.Message.self, data) { LocalStore.shared.merge(body.entries) }
        case "addons":
            if isMain, let body = TVConnection.body(AddonList.Message.self, data) { StremioStore.shared.merge(body.entries) }
        case "trakt":
            guard let body = TVConnection.body(Message.TraktState.self, data) else { return }
            remember { $0.trakt = body.signedIn }
        case "profiles":
            // Before a TV that is being added has been saved, this is not about the TV in use.
            guard !isPairing, isRecognised, connection.fingerprint == paired?.fingerprint, let body = TVConnection.body(Message.Profiles.self, data) else { return }
            remember { ($0.profiles, $0.profile, $0.group) = (body.profiles, body.profile, body.group) }
        case "refresh":
            // The TV's Refresh button asks this device to bring its TorBox lists, Trakt history and library in step,
            // which sends the new positions and library back to the TV. Nothing is sent back that asks for a refresh.
            guard refreshing == nil else { return }
            refreshing = Task {
                defer { refreshing = nil }
                await app.pullToRefresh()
                // The TV's screen may ask again before the new library reaches it: send what has changed once more.
                if isRecognised {
                    sendPositions()
                    libraryChanged()
                }
            }
        case "error":
            needsCode = false
        default: break
        }
    }

    private func read(_ new: Message.State) {
        // Small differences are only the time the message took.
        let isSmooth = new.status == "playing" && state?.status == "playing" && state?.file == new.file && abs(new.position - livePosition) < 1
        var new = new
        if new.status == "playing" {
            // The TV measures its position a few times a second, so a reading is a little old when it arrives.
            new.position += Self.readingAge
            // Each reading is off by a different amount, so the position moves only part of the way.
            if isSmooth { new.position = livePosition + (new.position - livePosition) * 0.3 }
        }
        StremioStore.shared.learn(from: new)
        stateRead = .now
        state = new
        TVControls.shared.update()
    }

    // MARK: Helpers

    static var deviceId: String {
        if let saved = Keychain.text("device") { return saved }
        let new = UUID().uuidString
        Keychain.set(new, for: "device")
        return new
    }

    static func explain(_ error: Error, _ name: String, isPlayingHere: Bool = true) -> String {
        switch error as? TVError {
        case .refused("notOpen"): "Open AirTV on \(name), then try again. This device can also do that by itself: set it up in Settings, under TV."
        case .refused("noRemote"): "This device cannot find the remote control of \(name). Check that both are on the same network."
        case .refused(let code) where code.hasPrefix("open "): "\(name) could not open AirTV. If it no longer opens there by hand either, install it again."
        case .refused("format"): "The TV could not play this video. You can keep watching here."
        case .refused("link"), .refused("torbox"): "The TV could not reach this video at TorBox. Try again in a moment."
        case .refused("offline"): TwitchFailure.offline.text
        case .refused("twitch"): "Twitch did not give \(name) a stream. You can keep watching here."
        case .refused("gone"): "This video is no longer in TorBox."
        case .refused("ended"): TorBoxError.ended.localizedDescription
        case .refused("waiting"): TorBoxError.waiting.localizedDescription
        case .refused("noKey"): "The TV does not have your TorBox key. Send it from Settings."
        case .refused("noProfile"): "Choose your profile on \(name) first, in Settings, under TV."
        case .refused("profile"): "That profile is no longer on \(name), or there are eight already."
        case .refused("busy"): "Someone else is watching on \(name)."
        case .refused("notPaired"): "\(name) no longer knows this device. Forget the TV in Settings, then add it again."
        case .refused("version"): "Update AirTV on the TV and on this device."
        case .identityChanged: "This is not the TV you paired with. If AirTV was installed again there, forget the TV in Settings and add it again."
        default: "\(name) did not answer." + (isPlayingHere ? " Your video is still playing here." : "")
        }
    }

    private func log(_ text: String) { EventLog.shared.add("TV: \(text)") }
}
