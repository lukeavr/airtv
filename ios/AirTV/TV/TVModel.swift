import SwiftUI

/// The paired TV as the screens see it: whether it is on, what it is playing, and moving videos to and from it.
@MainActor
@Observable
final class TVModel {
    static let shared = TVModel()

    enum Power { case unknown, checking, ready, on, off }

    /// How far a video has got on its way to the TV.
    enum Step: Equatable {
        case checking, waking, opening, loading
        /// The TV did not switch on in time.
        case stayedOff
    }

    private(set) var paired = PairedTV.load()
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
    @ObservationIgnored private let app = AppModel.shared
    @ObservationIgnored private var stateRead = Date.now
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var reconnecting: Task<Void, Never>?
    @ObservationIgnored private var isRecognised = false
    @ObservationIgnored private var startingFile = ""
    @ObservationIgnored private var starting: CheckedContinuation<Result<Message.Started, TVError>, Never>?
    @ObservationIgnored private var loadTimes = SavedFile<LoadTimes>("load-times").load() ?? LoadTimes()
    @ObservationIgnored private var openTimes = SavedFile<LoadTimes>("open-times").load() ?? LoadTimes()
    @ObservationIgnored private var volumeWanted: Double?
    @ObservationIgnored private var volumeChange = 0.0
    /// The volume the TV was last known to have, and when.
    @ObservationIgnored private var volumeSent: Double?
    @ObservationIgnored private var volumeRead = Date.distantPast
    @ObservationIgnored private var volumeWork: Task<Void, Never>?
    @ObservationIgnored private var pairingHost = (host: "", port: Int?.none)
    /// One check at a time, so that the launch check and a pull-to-refresh never open the connection twice.
    @ObservationIgnored private var checkingWork: Task<Void, Never>?
    /// An open that is still under way, so that two callers do not open the connection twice.
    @ObservationIgnored private var opening: Task<Void, Error>?
    /// The refresh asked for by the TV's Refresh button, so that repeated presses do not pile up.
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    private static let wakeSignals = [0.0, 3, 8]
    private static let wakeLimit = 45.0
    private static let openLimit = 15.0
    private static let startLimit = 30.0
    private static let readingAge = 0.1
    private static let volumeLife = 5.0

    private init() {
        connection.onMessage = { [weak self] type, data in self?.receive(type, data) }
        connection.onClose = { [weak self] reason in self?.dropped(reason) }
    }

    var name: String { paired?.name ?? "TV" }

    /// A video is on the TV, even when it is paused.
    var isPlaying: Bool { state.map { !["idle", "ended", "error"].contains($0.status) } ?? false }

    /// The position at this moment. The TV sends it once a second.
    var livePosition: Double {
        guard let state else { return 0 }
        return state.status == "playing" ? min(state.duration, state.position + Date.now.timeIntervalSince(stateRead)) : state.position
    }

    var video: Video? { state?.file.flatMap(FileID.init).flatMap { app.library.videos[$0] } }

    /// What is on the TV, by its real name when this device knows the video.
    var caption: Caption? {
        guard let state, isPlaying else { return nil }
        return video.map { TitleStore.shared.caption(for: $0) } ?? Caption(title: state.title ?? "Video", detail: state.folder ?? "")
    }

    var playingName: String? { video.map { TitleStore.shared.name(of: $0) } ?? state?.title }

    // MARK: Is the TV on?

    /// Connects when AirTV is already open on the TV, and reads what is playing so that the TV bar can show.
    /// It never wakes the TV or opens AirTV on it. A check that is already running is waited for.
    func check() async {
        guard paired != nil, step == nil else { return }
        if let checkingWork { return await checkingWork.value }
        let task = Task { await look() }
        checkingWork = task
        await task.value
        checkingWork = nil
    }

    private func look() async {
        // A dropped connection is being opened again already; it reads the state as soon as it gets through.
        guard reconnecting == nil else { return }
        // Already introduced: the TV's own messages keep the state current, so it is simply ready. If the connection
        // closed without the usual reconnect, open it again (never waking anything) and read the state anew.
        if isRecognised, connection.isOpen { return power = .ready }
        if isRecognised { isRecognised = false }
        power = .checking
        let on = await isOn()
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
        if let welcome = try? await recognise() {
            power = welcome.appOpen ? .ready : .on
        } else if !isRecognised, state != nil {
            state = nil
            TVControls.shared.update()
        }
    }

    private func isOn() async -> Bool {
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
        if let host = paired.host, await TVProbe.answers(at: host) { return host }
        let finder = TVFinder()
        finder.start()
        defer { finder.stop() }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(250))
            guard let found = finder.found.first(where: { $0.name == paired.name }) ?? (finder.found.count == 1 ? finder.found.first : nil),
                  let address = await TVFinder.address(of: found.endpoint) else { continue }
            remember { ($0.host, $0.port) = (address.host, address.port) }
            return address.host
        }
        return nil
    }

    private func remember(_ change: (inout PairedTV) -> Void) {
        guard var tv = paired else { return }
        change(&tv)
        guard tv != paired else { return }
        paired = tv
        PairedTV.save(tv)
    }

    /// Opens AirTV's own connection and introduces this device.
    @discardableResult
    private func recognise() async throws -> Message.Welcome {
        guard let paired, let host = paired.host else { throw TVError.noAnswer }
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
        let welcome = try await connection.hello(deviceId: Self.deviceId, secret: paired.secret)
        if !isRecognised { connected(welcome) }
        return welcome
    }

    /// When the look on the TV was changed. Nil until the TV has said so, and for a TV that is too old.
    @ObservationIgnored private var lookOnTV: Double?
    @ObservationIgnored private var libraryOnTV: String?
    @ObservationIgnored private var sendingLibrary: Task<Void, Never>?

    private func connected(_ welcome: Message.Welcome) {
        isRecognised = true
        isReconnecting = false
        read(welcome.state)
        remember { ($0.name, $0.trakt) = (welcome.tvName, welcome.trakt) }
        sendPositions()
        sendUpNext()
        if !welcome.hasKey { sendKey() }
        // The addons on this device are the ones to use. A TV with its own list gets this one when they differ.
        if StremioStore.shared.isReady, welcome.stremio == nil || !Self.sameAddons(welcome.stremio ?? [], StremioStore.shared.forTV) { addonsChanged() }
        lookOnTV = welcome.look
        sendLook()
        libraryOnTV = welcome.library
        libraryChanged()
        if let state, state.status == "playing", let file = state.file { finishStart(file: file, position: state.position) }
        log("connected, app \(welcome.appVersion)")
    }

    /// Sends what has changed here since the last time. The TV takes 500 records in one message.
    func sendPositions() {
        guard isRecognised else { return }
        let now = TVConnection.now
        let changed = app.positions.changed(since: paired?.synced ?? 0)
        for start in stride(from: 0, to: changed.count, by: 500) {
            connection.send("positions", Message.Positions(records: Array(changed[start..<min(start + 500, changed.count)])))
        }
        remember { $0.synced = now }
    }

    /// Records from Trakt can be older than what was sent last, so everything is sent once more. The TV keeps the newest of each.
    func sendAllPositions() {
        remember { $0.synced = nil }
        sendPositions()
    }

    /// Sends Trakt's Up Next, so that the TV shows the same Continue Watching.
    func sendUpNext() {
        guard isRecognised, app.upNext.read > 0 else { return }
        connection.send("upnext", app.upNext)
    }

    /// Sends the library when the TV has another one. The TV keeps it, and then works by itself.
    func libraryChanged() {
        sendingLibrary?.cancel()
        let titles = TitleStore.shared
        // A device without a key for The Movie Database does not replace a library that has pictures.
        guard isRecognised, let libraryOnTV, titles.isReady, titles.waiting == 0, !titles.key.isEmpty || libraryOnTV.isEmpty else { return }
        let (catalogue, library, key) = (titles.catalogue, app.library, titles.key)
        guard !catalogue.cards.isEmpty else { return }
        sendingLibrary = Task {
            let made = await Task.detached(priority: .utility) { LibraryForTV(catalogue, library, movieKey: key) }.value
            guard !Task.isCancelled, isRecognised, made.version != self.libraryOnTV else { return }
            for part in made.parts { connection.send("library", part) }
            self.libraryOnTV = made.version
            log("library sent, \(catalogue.cards.count) titles in \(made.parts.count) parts")
        }
    }

    /// Sends the accent and wallpaper when they are newer than what the TV has.
    func sendLook() {
        guard isRecognised, let lookOnTV, Appearance.shared.changed > lookOnTV else { return }
        self.lookOnTV = Appearance.shared.changed
        connection.send("look.set", Appearance.shared.forTV)
    }

    func sendKey() { connection.send("key.set", Message.KeySet(torboxKey: app.key)) }

    /// Whether the TV has the same addons, in the same order, with the same names.
    private static func sameAddons(_ onTV: [Message.StremioEntry], _ here: [(address: String, name: String)]) -> Bool {
        guard onTV.count == here.count else { return false }
        return zip(onTV, here).allSatisfy { pair in pair.0.address == pair.1.address && pair.0.name == pair.1.name }
    }

    /// Sends the Stremio addons, so that the TV can look titles up by itself. An empty list makes the TV forget them.
    func addonsChanged() {
        guard isRecognised else { return }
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
        guard paired != nil, step == nil else { return }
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

    func handOff(_ session: PlayerSession) {
        guard step == nil || step == .stayedOff else { return }
        notice = nil
        step = .checking
        work = Task { await carry(session) }
    }

    private func carry(_ session: PlayerSession) async {
        do {
            try await move(session)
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
        starting?.resume(returning: .failure(.closed))
        starting = nil
        step = nil
    }

    private func move(_ session: PlayerSession) async throws {
        let player = PlayerModel.shared
        _ = try session.plan()
        let begun = Date.now
        var woken = false
        if !isRecognised, await !isOn() {
            woken = true
            try await wake()
        }
        try Task.checkCancellation()
        step = .opening
        try await openApp()
        step = .loading
        // The iPad has kept playing, and the tracks may have changed meanwhile.
        let plan = try session.plan()
        var started: Message.Started?
        while started == nil {
            let isMoving = player.isPlaying
            let lead = isMoving ? loadTimes.lead(woken: woken) : 0
            let seeks = session.jumps
            guard var handoff = try await session.handoff(plan, lead: lead) else { throw CancellationError() }
            if isMoving { handoff.playAt = TVConnection.now + lead * 1000 + connection.clockDifference }
            startingFile = handoff.file
            connection.send("handoff", handoff)
            // After a skip, the video is sent again for the new place.
            started = try await waitForStart(limit: max(Self.startLimit, lead + 25)) { session.jumps != seeks || player.isPlaying != isMoving }
        }
        guard let started else { return }
        let gap = started.position - player.livePosition
        if let time = started.loadTime {
            loadTimes.add(time, woken: woken)
            SavedFile<LoadTimes>("load-times").save(loadTimes)
        }
        log("started \(seconds(Date.now.timeIntervalSince(begun))) after the tap, loaded in \(seconds(started.loadTime ?? 0)), "
            + "\(seconds(abs(gap))) \(gap >= 0 ? "ahead" : "behind")\(woken ? ", after waking" : "")")
        notice = plan.notices.isEmpty ? nil : plan.notices.joined(separator: " ")
        power = .ready
        let (place, left) = (player.livePosition, Date.now)
        session.movedToTV()
        showsRemote = true
        Task {
            try? await Task.sleep(for: .seconds(5))
            guard state?.status == "playing" else { return }
            log("5 s later, " + Self.difference(livePosition - place - Date.now.timeIntervalSince(left)))
        }
    }

    // MARK: Bringing a video back

    /// How far ahead of the TV this device opens a video, so that it is ready when the TV gets there.
    var openingTime: Double { openTimes.lead(woken: false) }

    /// Starts the opened video at the moment the TV reaches the same place, then stops the TV.
    func moveBack(to session: PlayerSession, isMoving: Bool) async {
        let player = PlayerModel.shared
        let begun = Date.now
        while session.phase == .opening, !session.isClosed { try? await Task.sleep(for: .milliseconds(50)) }
        guard session.phase == .playing, !session.isClosed else { return }
        guard isMoving else { return stop() }
        openTimes.add(Date.now.timeIntervalSince(begun), woken: false)
        SavedFile<LoadTimes>("open-times").save(openTimes)
        for _ in 0..<4 where player.state.paused && state?.status == "playing" {
            let wait = player.state.position - livePosition
            if wait > -0.05, wait < 20 {
                try? await Task.sleep(for: .seconds(max(0, wait - Self.resumeTime)))
                break
            }
            // The TV is already past this place, or was moved.
            let seeks = player.state.seeks
            session.seek(to: livePosition + 3)
            for _ in 0..<80 where player.state.seeks == seeks { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !session.isClosed else { return }
        let gap = player.state.position - livePosition
        player.play()
        // This device tells Trakt about the video from here on.
        stop(moved: TraktStore.shared.isSignedIn)
        log("back here after \(seconds(Date.now.timeIntervalSince(begun))), " + Self.difference(gap))
    }

    private static func difference(_ gap: Double) -> String { "\(seconds(abs(gap))) \(gap >= 0 ? "ahead" : "behind")" }

    /// About how long a paused video takes to make sound again.
    private static let resumeTime = 0.1

    /// Opens AirTV on the TV if it is not on screen, and waits until it is.
    private func openApp() async throws {
        if let welcome = try? await recognise(), welcome.appOpen { return }
        guard let host = await findHost() else { throw TVError.noAnswer }
        try await remote.connect(host: host)
        try await remote.launchAirTV()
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
        guard starting != nil, file == startingFile, abs(position - PlayerModel.shared.livePosition) < 10 else { return }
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

    func control(_ action: String, _ value: Message.Control.Value? = nil) {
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

    func seek(to position: Double) { control("seek", .number(min(max(0, position), max(0, (state?.duration ?? 0) - 1)))) }

    func stop(moved: Bool = false) {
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
        volume = try? await remote.volume()
        (volumeSent, volumeRead) = (volume, .now)
    }

    func setVolume(_ level: Double) {
        volume = level
        (volumeWanted, volumeChange) = (level, 0)
        sendVolume()
    }

    func changeVolume(by change: Double) {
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
            if level == nil { level = try await remote.volume() }
            guard let known = level else {
                // Some sound systems do not share their volume, and only take steps.
                return try await remote.stepVolume(up: change > 0)
            }
            level = min(100, max(0, known + change))
        }
        guard let level else { return }
        try await remote.setVolume(Int(level.rounded()))
        (volumeSent, volumeRead) = (level, .now)
        if volumeWanted == nil, volumeChange == 0 { volume = level }
    }

    private func openRemote() async throws {
        guard !remote.isOpen else { return }
        guard let host = paired?.host else { throw TVError.noAnswer }
        try await remote.connect(host: host)
    }

    // MARK: Pairing

    func pair(with found: TVFinder.Found) async throws {
        guard let address = await TVFinder.address(of: found.endpoint) else { throw TVError.noAnswer }
        try await pair(host: address.host, port: address.port)
    }

    /// Connects to the TV and asks it to show a code.
    func pair(host: String, port: Int? = nil) async throws {
        pairingHost = (host, port)
        // LG's own question appears on the TV here. Without it, the TV cannot be opened from this device later.
        try await remote.connect(host: host)
        try await remote.launchAirTV()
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
            id: done.tvId, name: done.tvName, secret: done.secret, fingerprint: connection.fingerprint, host: pairingHost.host, port: pairingHost.port
        )
        PairedTV.save(tv)
        paired = tv
        needsCode = false
        sendKey()
        try await recognise()
        power = .ready
        log("paired")
    }

    func cancelPairing() {
        needsCode = false
        if paired == nil { connection.close() }
    }

    func rename(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        connection.send("tv.rename", Message.Rename(tvName: name))
        remember { $0.name = name }
    }

    func forget() {
        if isRecognised { connection.send("device.forget", Message.Empty()) }
        isRecognised = false
        connection.close()
        remote.close()
        PairedTV.save(nil)
        (paired, state, power, showsRemote) = (nil, nil, .unknown, false)
    }

    // MARK: Messages from the TV

    private func receive(_ type: String, _ data: Data) {
        switch type {
        case "state":
            guard let new = TVConnection.body(Message.State.self, data) else { return }
            let wasPlaying = isPlaying
            read(new)
            if isPlaying { TraktStore.shared.watch() } else if wasPlaying { TraktStore.shared.sync(after: paired?.trakt == true ? 15 : 5) }
            if new.status == "idle", showsRemote, starting == nil { showsRemote = false }
        case "started":
            // The video that is being replaced can still report too.
            if let body = TVConnection.body(Message.Started.self, data), body.file == startingFile { finish(.success(body)) }
        case "failed":
            let body = TVConnection.body(Message.Failed.self, data)
            if body == nil || body?.file == startingFile { finish(.failure(.refused(body?.reason ?? "unknown"))) }
        case "positions":
            guard let records = TVConnection.body(Message.Positions.self, data)?.records else { return }
            if app.merge(records), !isPlaying { TraktStore.shared.sync(after: 10) }
        case "upnext":
            // From another iPad or iPhone, or a show removed from Continue Watching on the TV.
            if let list = TVConnection.body(UpNextList.self, data) { app.merge(list) }
        case "trakt":
            guard let body = TVConnection.body(Message.TraktState.self, data) else { return }
            remember { $0.trakt = body.signedIn }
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

    static func explain(_ error: Error, _ name: String) -> String {
        switch error as? TVError {
        case .refused("format"): "The TV could not play this video. You can keep watching here."
        case .refused("link"), .refused("torbox"): "The TV could not reach this video at TorBox. Try again in a moment."
        case .refused("gone"): "This video is no longer in TorBox."
        case .refused("noKey"): "The TV does not have your TorBox key. Send it from Settings."
        case .refused("notPaired"): "\(name) no longer knows this device. Forget the TV in Settings, then add it again."
        case .refused("version"): "Update AirTV on the TV and on this device."
        case .identityChanged: "This is not the TV you paired with. If AirTV was installed again there, forget the TV in Settings and add it again."
        default: "\(name) did not answer. Your video is still playing here."
        }
    }

    private func log(_ text: String) { EventLog.shared.add("TV: \(text)") }
}
