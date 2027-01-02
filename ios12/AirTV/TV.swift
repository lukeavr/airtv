import Foundation

/// The TV: whether it is on, what it is playing, and moving videos to and from it. It follows the main app's `TVModel`.
///
/// Everything is kept on the main thread. A handover waits for many answers, one after the other, so it runs in the background and asks from there.
final class TV {
    static let shared = TV()

    enum Power { case unknown, checking, ready, on, off }

    /// How far a video has got on its way to the TV.
    enum Step: Equatable {
        case checking, waking, opening, loading
        /// Another profile's video plays there, and this waits for the answer whether to replace it.
        case asking(String)
    }

    /// What goes to the TV. The place is asked for as late as possible, because this iPad plays on meanwhile.
    struct Request {
        var video: Video
        /// Seconds. Nil once the player here has gone.
        var place: () -> Double?
        /// The place moves, so the TV has to start further on.
        var isMoving: () -> Bool
        var duration: Double
        var audio: Int
        var subtitle: String
        var tracks: Message.Tracks
    }

    /// Every paired TV. The first one is in use.
    private(set) var all = PairedTV.loadAll()
    var paired: PairedTV? { all.first }
    var name: String { paired?.name ?? "TV" }
    private(set) var power = Power.unknown
    private(set) var state: Message.State?
    private(set) var step: Step? { didSet { if step != oldValue { Change.tv.post() } } }
    /// Until when the TV's state is known to be right.
    private var stateRead = Date()

    private let session = TVSession()
    private let lg = LG()
    private var isRecognised = false
    private var isPairing = false
    private var clockDifference = 0.0
    private var libraryOnTV: String?
    private var sending = 0
    private var choicesOnTV: Message.Choices?
    /// The TV shares its addons in both directions. An older one only takes the whole list.
    private var sharesAddons = false
    private var reconnecting: Job?
    private var isChecking = false
    private var job: Job?
    private var startingFile = ""
    private var starting: ((Result<Message.Started, LinkError>) -> Void)?
    private var replacing: ((Bool) -> Void)?
    private var finder: TVFinder?
    /// Only for work in the background. The main thread never waits for it.
    private let recognising = NSLock()
    private let loadTimesFile = SavedFile<LoadTimes>("load-times")

    private static let wakeLimit = 45.0
    private static let openLimit = 20.0
    private static let startLimit = 30.0
    private static let readingAge = 0.1

    private init() {
        session.onMessage = { [weak self] in self?.receive($0, $1) }
        session.onClose = { [weak self] in self?.dropped($0) }
    }

    var isPlaying: Bool { state.map { !["idle", "ended", "error"].contains($0.status) } ?? false }
    /// The name of another profile whose video plays on the TV. What it is stays with that profile.
    var busy: String? { state?.busy }
    var needsProfile: Bool { paired?.needsProfile ?? false }

    /// The position at this moment. The TV sends it once a second.
    var livePosition: Double {
        guard let state else { return 0 }
        guard state.status == "playing" else { return state.position }
        let place = state.position + Date().timeIntervalSince(stateRead)
        return state.duration > 0 ? min(state.duration, place) : place
    }

    static var deviceId: String {
        if let saved = Keychain.text("device") { return saved }
        let new = UUID().uuidString
        Keychain.set(new, for: "device")
        return new
    }

    // MARK: The wake signal

    /// The TV's network address, which the wake signal needs. It is only kept in the Keychain.
    var mac: String {
        get { Keychain.text("mac") ?? "" }
        set { Keychain.set(newValue.isEmpty ? nil : newValue, for: "mac") }
    }

    // MARK: Several TVs

    func use(_ id: String) {
        guard step == nil, let index = all.firstIndex(where: { $0.id == id }), index != 0 else { return }
        leave()
        var tv = all.remove(at: index)
        // It has not had any watch history from here, or not all of it.
        tv.synced = nil
        all.insert(tv, at: 0)
        PairedTV.save(all)
        check()
    }

    func forget(_ id: String) {
        guard step == nil else { return }
        let isUsed = id == paired?.id
        if isUsed {
            if isRecognised { session.send("device.forget") }
            leave()
        }
        all.removeAll { $0.id == id }
        PairedTV.save(all)
        Change.tv.post()
        if isUsed { check() }
    }

    func forgetAll() {
        if isRecognised { session.send("device.forget") }
        leave()
        all = []
        PairedTV.save([])
        Change.tv.post()
    }

    private func leave() {
        reconnecting?.cancel()
        (reconnecting, isRecognised, state, power, libraryOnTV) = (nil, false, nil, .unknown, nil)
        session.close()
        lg.close()
        Change.tv.post()
    }

    private func remember(_ change: (inout PairedTV) -> Void) {
        guard var tv = paired else { return }
        change(&tv)
        guard tv != paired else { return }
        all[0] = tv
        PairedTV.save(all)
    }

    // MARK: Is the TV on?

    /// Connects when AirTV is already open on the TV, and reads what is playing. It never wakes the TV or opens AirTV on it.
    func check() {
        guard paired != nil, step == nil, !isPairing, !isChecking, reconnecting == nil, !isRecognised else { return }
        isChecking = true
        power = .checking
        Change.tv.post()
        let id = paired?.id
        Work.run({ self.lookForTV() }) { power in
            self.isChecking = false
            guard self.step == nil, self.paired?.id == id else { return }
            self.power = power
            if power == .off { self.state = nil }
            Change.tv.post()
        }
    }

    private func lookForTV() -> Power {
        if let welcome = try? recognise() { return welcome.appOpen ? .ready : .on }
        guard isOn() else { return .off }
        // It can have been found at another address.
        return (try? recognise())?.appOpen == true ? .ready : .on
    }

    /// Runs in the background, as everything below that returns or throws.
    private func isOn() -> Bool {
        guard let host = findHost() else { return false }
        guard Work.main({ paired?.isAppleTV == false && LG.isAllowed }) else { return true }
        guard case .success? = Work.wait(10, { self.lg.connect(host: host, done: $0) }) else { return true }
        return Work.wait(6) { self.lg.isAwake(done: $0) } ?? true
    }

    /// The saved address if the TV answers there, or its new one if it can be found by name.
    private func findHost() -> String? {
        guard let tv = Work.main({ paired }) else { return nil }
        let port = tv.isAppleTV ? tv.port ?? TVSession.ports[0] : 3001
        if let host = tv.host, Work.wait(3, { Wake.answers(host, port: port, done: $0) }) == true { return host }
        let found: TVFinder.Found? = Work.wait(2.5) { done in
            let finder = TVFinder()
            self.finder = finder
            finder.start { if $0.name == tv.name { done($0) } }
        }
        return Work.main {
            finder?.stop()
            finder = nil
            guard let found, paired?.id == tv.id else { return nil }
            remember { ($0.host, $0.port) = (found.host, found.port) }
            return found.host
        }
    }

    /// Opens AirTV's own connection and introduces this device.
    @discardableResult
    private func recognise() throws -> Message.Welcome {
        // Two at once would each open a connection.
        recognising.lock()
        defer { recognising.unlock() }
        guard let tv = Work.main({ isPairing ? nil : paired }), let host = tv.host else { throw LinkError.noAnswer }
        if Work.main({ session.link?.fingerprint != tv.fingerprint }) {
            // A TV that is off would otherwise be asked at every port.
            if !tv.isAppleTV, Work.wait(3, { Wake.answers(host, done: $0) }) != true { throw LinkError.noAnswer }
            let ports = tv.port.map { port in [port] + TVSession.ports.filter { $0 != port } } ?? TVSession.ports
            let opened: Result<Void, LinkError> = Work.wait(25) { self.session.open(host: host, ports: ports, fingerprint: tv.fingerprint, done: $0) } ?? .failure(.noAnswer)
            try opened.get()
        }
        let sent = nowInMilliseconds
        let hello = Message.Hello(deviceId: Work.main { Self.deviceId }, secret: tv.secret, time: sent, lastSync: 0)
        let welcome = try ask("hello", hello, for: Message.Welcome.self)
        return try Work.main {
            guard paired?.id == tv.id else { throw LinkError.closed }
            clockDifference = welcome.time - (sent + nowInMilliseconds) / 2
            if !isRecognised { connected(welcome) }
            return welcome
        }
    }

    private func ask<Body: Encodable, Answer: Decodable>(_ type: String, _ body: Body, for answer: Answer.Type) throws -> Answer {
        let reply: Result<[String: Any], LinkError> = Work.wait(12) { self.session.request(type, Self.dictionary(body), done: $0) } ?? .failure(.noAnswer)
        guard let value = Self.value(answer, try reply.get()) else { throw LinkError.refused("version") }
        return value
    }

    private static func dictionary(_ body: some Encodable) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(body))) as? [String: Any] ?? [:]
    }

    private static func value<Body: Decodable>(_ type: Body.Type, _ body: [String: Any]) -> Body? {
        (try? JSONSerialization.data(withJSONObject: body)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func send(_ type: String, _ body: some Encodable) { session.send(type, Self.dictionary(body)) }

    // MARK: Connected

    private func connected(_ welcome: Message.Welcome) {
        read(welcome.state)
        remember {
            ($0.name, $0.trakt, $0.kind, $0.app) = (welcome.tvName, welcome.trakt, welcome.kind, welcome.app)
            let isOther = $0.profiles != nil && $0.profile?.id != welcome.profile?.id
            if welcome.isEmpty == true || isOther { $0.synced = nil }
            ($0.profiles, $0.profile, $0.group) = (welcome.profiles, welcome.profile, welcome.group)
        }
        // Whose device this is comes first. Until then, the TV is not told anything, so nobody's history ends up with someone else's.
        guard !needsProfile else { return log("connected without a profile, app \(welcome.appVersion)") }
        isRecognised = true
        reconnecting?.cancel()
        reconnecting = nil
        sendPositions()
        sendUpNext()
        sendLocal(Model.shared.local.all)
        sharesAddons = welcome.sharesAddons == true
        if sharesAddons || Addons.shared.isReady && welcome.stremio != Addons.shared.forTV { sendAddons(Addons.shared.shared) }
        if !Model.shared.key.isEmpty, !welcome.hasKey || paired?.needsKey == true { sendKey() }
        (libraryOnTV, choicesOnTV) = (welcome.library, nil)
        sendChoices()
        libraryChanged()
        log("connected, app \(welcome.appVersion)")
        Change.tv.post()
    }

    /// Sends what has changed here since the last time. The TV takes 500 records in one message.
    func sendPositions() {
        guard isRecognised else { return }
        let now = nowInMilliseconds
        let changed = Model.shared.positions.changed(since: paired?.synced ?? 0)
        for start in stride(from: 0, to: changed.count, by: 500) {
            send("positions", Message.Positions(records: Array(changed[start..<min(start + 500, changed.count)])))
        }
        remember { $0.synced = now }
    }

    /// Records from a file can be older than what was sent last, so everything is sent once more. The TV keeps the newest of each.
    func sendAllPositions() {
        for index in all.indices { all[index].synced = nil }
        PairedTV.save(all)
        sendPositions()
    }

    func sendUpNext() {
        guard isRecognised, Model.shared.upNext.read > 0 else { return }
        send("upnext", Model.shared.upNext)
    }

    func sendLocal(_ entries: [LocalEntry]) {
        guard isRecognised else { return }
        for start in stride(from: 0, to: entries.count, by: LocalLibrary.messageSize) {
            send("local", LocalLibrary.Message(entries: Array(entries[start..<min(start + LocalLibrary.messageSize, entries.count)])))
        }
    }

    func sendAddons(_ entries: [AddonEntry]) {
        guard isRecognised, !entries.isEmpty else { return }
        if sharesAddons { send("addons", AddonList.Message(entries: entries)) } else { send("stremio.set", Message.StremioSet(addons: Addons.shared.forTV)) }
    }

    /// The TV's own sign-in to Trakt. Nil signs it out.
    func setTrakt(_ tokens: TraktTokens?, clientID: String) {
        guard isRecognised else { return }
        send("trakt.set", tokens.map { Message.TraktSet(clientId: clientID, access: $0.access, refresh: $0.refresh, expiresIn: $0.expires.timeIntervalSinceNow) } ?? Message.TraktSet())
    }

    private func sendKey() {
        send("key.set", Message.KeySet(torboxKey: Model.shared.key))
        remember { $0.needsKey = nil }
    }

    /// The TVs that are not connected now get the new key the next time they are.
    func keyChanged() {
        guard !Model.shared.key.isEmpty else { return }
        for index in all.indices { all[index].needsKey = true }
        PairedTV.save(all)
        if isRecognised { sendKey() }
    }

    /// An Apple TV chooses tracks by itself, in the languages chosen here.
    func sendChoices() {
        let choices = Message.Choices(audioLanguage: Options.audioLanguage, subtitleLanguage: Options.subtitleLanguage, showHidden: Options.showHidden)
        guard isRecognised, paired?.isAppleTV == true, choices != choicesOnTV else { return }
        choicesOnTV = choices
        send("choices", choices)
    }

    /// Sends the library when the TV has another one. The TV keeps it, and then works by itself.
    func libraryChanged() {
        let titles = Titles.shared
        // A device without a key for The Movie Database does not replace a library that has pictures.
        guard isRecognised, let onTV = libraryOnTV, titles.isReady, titles.waiting == 0, titles.problem == nil, !titles.key.isEmpty || onTV.isEmpty else { return }
        let (catalogue, library, key, isAppleTV) = (titles.catalogue, Model.shared.library, titles.key, paired?.isAppleTV == true)
        guard !catalogue.cards.isEmpty else { return }
        sending += 1
        let number = sending
        Work.run({ LibraryForTV(catalogue, library, movieKey: key) }) { made in
            guard number == self.sending, self.isRecognised, made.version != self.libraryOnTV else { return }
            if isAppleTV {
                for part in titles.forAppleTV(version: made.version) { self.send("matches", part) }
            } else {
                for part in made.parts { self.send("library", part) }
            }
            self.libraryOnTV = made.version
            self.log("library sent, \(catalogue.cards.count) titles in \(made.parts.count) parts")
        }
    }

    // MARK: Losing the connection

    /// The TV keeps playing without this device, so the connection is simply opened again.
    private func dropped(_ reason: String) {
        let wasRecognised = isRecognised
        isRecognised = false
        defer { Change.tv.post() }
        guard wasRecognised, step == nil || starting != nil else { return }
        log("connection dropped (\(reason))")
        guard isPlaying || starting != nil else { return power = .unknown }
        reconnect()
    }

    private func reconnect() {
        guard reconnecting == nil else { return }
        let job = Job()
        reconnecting = job
        Work.run({
            for delay in [1.0, 2, 4] + Array(repeating: 8, count: 40) {
                Thread.sleep(forTimeInterval: delay)
                if job.isCancelled || Work.main({ self.isRecognised }) { return }
                if (try? self.recognise()) != nil { return }
            }
        }) {
            guard self.reconnecting === job else { return }
            self.reconnecting = nil
            if !self.isRecognised { (self.state, self.power) = (nil, .unknown) }
            Change.tv.post()
        }
    }

    /// The app is on the screen again.
    func returned() {
        guard paired != nil, step == nil, !isPairing, !isRecognised else { return }
        if isPlaying { reconnect() } else { check() }
    }

    // MARK: Handing a video over

    func text(for step: Step) -> String {
        switch step {
        case .checking: return "Looking for \(name)"
        case .waking: return "Waking \(name)"
        case .opening: return "Opening AirTV on \(name)"
        case .loading: return "Starting on \(name)"
        case .asking(let other): return "\(other) is watching on \(name). Play this instead?"
        }
    }

    /// `done` gets nil when the video plays on the TV, and otherwise what went wrong. The text is empty when it was called off by hand.
    func handOff(_ request: Request, done: @escaping (String?) -> Void) {
        guard step == nil, paired != nil else { return done("The TV is busy.") }
        let job = Job()
        self.job = job
        reconnecting?.cancel()
        reconnecting = nil
        step = .checking
        Work.attempt({ try self.move(request, job) }) { result in
            self.step = nil
            self.job = nil
            switch result {
            case .success: done(nil)
            case .failure(is CancellationError): done("")
            case .failure(let error):
                self.log("handoff failed, \((error as? LinkError)?.summary ?? (error as? TorBoxError)?.code ?? "unknown")")
                done(self.explain(error))
            }
        }
    }

    func cancelHandoff() {
        if starting != nil { control("stop") }
        job?.cancel()
        replacing?(false)
        replacing = nil
        finish(.failure(.closed))
    }

    /// The answer to `Step.asking`.
    func replaceOther() {
        replacing?(true)
        replacing = nil
    }

    private func show(_ step: Step) { Work.main { self.step = step } }

    private func move(_ request: Request, _ job: Job) throws {
        let begun = Date()
        let woken = try openTV(job)
        show(.loading)
        var loadTimes = loadTimesFile.load() ?? LoadTimes()
        let link = try Model.shared.link(to: request.video.id)
        var replaces = false
        while true {
            try job.check()
            let isMoving = Work.main { request.isMoving() }
            let lead = isMoving ? loadTimes.lead(woken: woken) : 0
            let limit = max(Self.startLimit, lead + 25)
            let result: Result<Message.Started, LinkError>? = Work.wait(limit) { done in
                guard let place = request.place() else { return done(.failure(.closed)) }
                var handoff = self.handoff(request, link, at: place + lead)
                if replaces { handoff.replaces = true }
                if isMoving { handoff.playAt = nowInMilliseconds + lead * 1000 + self.clockDifference }
                self.startingFile = handoff.file
                self.starting = done
                self.send("handoff", handoff)
            }
            Work.main { starting = nil }
            try job.check()
            switch result {
            case .success(let started)?:
                if let time = started.loadTime {
                    loadTimes.add(time, woken: woken)
                    loadTimesFile.save(loadTimes)
                }
                Work.main { power = .ready }
                return log("started \(seconds(Date().timeIntervalSince(begun))) after the tap, loaded in \(seconds(started.loadTime ?? 0))\(woken ? ", after waking" : "")")
            case .failure(.refused("busy"))? where !replaces:
                try askToReplace(job)
                replaces = true
            case .failure(let error)?:
                Work.main { control("stop") }
                throw error
            case nil:
                Work.main { control("stop") }
                throw LinkError.noAnswer
            }
        }
    }

    private func handoff(_ request: Request, _ link: String, at place: Double) -> Message.Handoff {
        let (video, titles) = (request.video, Titles.shared)
        return Message.Handoff(
            file: video.id.description, link: link, title: titles.name(of: video), folder: video.folderName, position: place, duration: request.duration,
            audio: request.audio, subtitle: request.subtitle,
            srt: Model.shared.library.subtitles(for: video).map { Message.FileRef(file: $0.id.description, title: $0.name) },
            next: titles.following(video).map { Message.FileRef(file: $0.id.description, title: titles.name(of: $0)) },
            tracks: request.tracks, deviceName: ThisDevice.name, source: Model.shared.handoffSource(of: video.id)
        )
    }

    /// Another profile is watching. Goes on when its video may be replaced, and ends the handoff otherwise.
    private func askToReplace(_ job: Job) throws {
        let isAllowed: Bool? = Work.wait(5 * 60) { done in
            self.replacing = done
            self.step = .asking(self.busy ?? "Someone else")
        }
        guard isAllowed == true else { throw CancellationError() }
        try job.check()
        show(.loading)
        // The connection can have been lost meanwhile.
        if !Work.main({ isRecognised }) { try recognise() }
    }

    /// Switches the TV on when it is off, and opens AirTV there. Returns whether it had to be woken.
    private func openTV(_ job: Job) throws -> Bool {
        if let welcome = try? recognise(), welcome.appOpen { return false }
        try job.check()
        // Opening an Apple TV needs its own remote control, which this app does not have yet.
        if Work.main({ paired?.isAppleTV == true }) {
            guard findHost() != nil, try recognise().appOpen else { throw LinkError.refused("notOpen") }
            return false
        }
        var woken = false
        if !isOn() {
            woken = true
            try wake(job)
        }
        try job.check()
        show(.opening)
        guard let host = findHost() else { throw LinkError.noAnswer }
        let connected: Result<Void, LinkError> = Work.wait(70) { self.lg.connect(host: host, done: $0) } ?? .failure(.noAnswer)
        try connected.get()
        let launched: LG.Reply = Work.wait(8) { self.lg.launchAirTV(handover: true, done: $0) } ?? .failure(.noAnswer)
        _ = try launched.get()
        let end = Date().addingTimeInterval(Self.openLimit)
        var failure: Error = LinkError.noAnswer
        while Date() < end {
            try job.check()
            do {
                if try recognise().appOpen { return woken }
            } catch {
                failure = error
                if case LinkError.identityChanged = error { throw error }
                if case LinkError.refused = error { throw error }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw failure
    }

    private func wake(_ job: Job) throws {
        guard let mac = Wake.bytes(Work.main { self.mac }) else { throw LinkError.refused("off") }
        show(.waking)
        let begun = Date()
        var signals = 0
        while Date().timeIntervalSince(begun) < Self.wakeLimit {
            try job.check()
            if signals < 4, Date().timeIntervalSince(begun) >= Double(signals) * 3 {
                signals += 1
                let result = Wake.send(mac)
                if result.sent == 0 { log("the wake signal was refused by iOS, error \(result.error)") }
            }
            if isOn() { return log("woke after \(seconds(Date().timeIntervalSince(begun))), \(signals) signals") }
            Thread.sleep(forTimeInterval: 1)
        }
        log("did not wake, \(signals) signals")
        throw LinkError.refused("stayedOff")
    }

    private func finish(_ result: Result<Message.Started, LinkError>) {
        starting?(result)
        starting = nil
    }

    // MARK: The remote

    func control(_ action: String, _ value: Message.Control.Value? = nil) {
        send("control", Message.Control(action: action, value: value))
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

    func seek(to place: Double) {
        let end = state?.duration ?? 0
        control("seek", .number(max(0, end > 0 ? min(place, end - 1) : place)))
    }

    /// `moved` says that the video goes on here, so that it does not count as stopped.
    func stop(moved: Bool = false) {
        control("stop", moved ? .text("moved") : nil)
        state = nil
        Change.tv.post()
    }

    func stepVolume(up: Bool) {
        guard let host = paired?.host, paired?.isAppleTV == false else { return }
        let step = { self.lg.stepVolume(up: up) { if case .failure(let error) = $0 { self.log("volume not changed, \(error.summary)") } } }
        if lg.isOpen { return step() }
        lg.connect(host: host) { if case .success = $0 { step() } }
    }

    private func change(_ edit: (inout Message.State) -> Void) {
        guard var state else { return }
        state.position = livePosition
        edit(&state)
        (self.state, stateRead) = (state, Date())
        Change.tv.post()
    }

    // MARK: Pairing

    /// Connects to the TV and asks it to show a code. An LG TV first asks for permission itself.
    func startPairing(host: String, port: Int?, kind: String?, done: @escaping (Error?) -> Void) {
        guard step == nil else { return done(LinkError.noAnswer) }
        leave()
        isPairing = true
        Work.attempt({
            // An introduction that was under way ends first.
            self.recognising.lock()
            self.recognising.unlock()
            if kind != PairedTV.appleTV {
                let connected: Result<Void, LinkError> = Work.wait(75) { self.lg.connect(host: host, done: $0) } ?? .failure(.noAnswer)
                try connected.get()
                let launched: LG.Reply = Work.wait(8) { self.lg.launchAirTV(handover: false, done: $0) } ?? .failure(.noAnswer)
                _ = try launched.get()
            }
            let ports = port.map { port in [port] + TVSession.ports.filter { $0 != port } } ?? TVSession.ports
            var failure: Error = LinkError.noAnswer
            for _ in 0..<15 {
                if !Work.main({ self.isPairing }) { throw CancellationError() }
                let opened: Result<Void, LinkError> = Work.wait(25) { self.session.open(host: host, ports: ports, fingerprint: nil, done: $0) } ?? .failure(.noAnswer)
                switch opened {
                case .success:
                    // The TV refuses while its app is still opening. It says nothing when it shows the code.
                    let reply: Result<[String: Any], LinkError>? = Work.wait(4) {
                        self.session.request("pair.start", Self.dictionary(Message.PairStart(deviceId: Self.deviceId, deviceName: ThisDevice.name)), limit: 1.5, done: $0)
                    }
                    guard case .failure(let error)? = reply else { return }
                    if case .noAnswer = error { return }
                    failure = error
                case .failure(let error): failure = error
                }
                Thread.sleep(forTimeInterval: 1)
            }
            throw failure
        }) { (result: Result<Void, Error>) in
            if case .failure(let error) = result {
                self.cancelPairing()
                self.log("pairing failed, \((error as? LinkError)?.summary ?? "called off")")
                return done(error)
            }
            done(nil)
        }
    }

    func finishPairing(code: String, host: String, port: Int?, kind: String?, done: @escaping (Error?) -> Void) {
        Work.attempt({
            let answer = try self.ask("pair.code", Message.PairCode(code: code), for: Message.PairDone.self)
            try Work.main {
                guard let fingerprint = self.session.link?.fingerprint else { throw LinkError.closed }
                let tv = PairedTV(
                    id: answer.tvId, name: answer.tvName, secret: answer.secret, fingerprint: fingerprint, host: host, port: port, kind: kind,
                    profiles: answer.profiles, profile: answer.profile, group: answer.group
                )
                self.all = [tv] + self.all.filter { $0.id != tv.id }
                PairedTV.save(self.all)
                self.isPairing = false
            }
            try self.recognise()
        }) { (result: Result<Void, Error>) in
            if case .failure(let error) = result { return done(error) }
            self.power = .ready
            self.log("paired")
            Change.tv.post()
            done(nil)
        }
    }

    func cancelPairing() {
        guard isPairing else { return }
        isPairing = false
        session.close()
        lg.close()
        check()
    }

    /// Links this device to a profile of the TV, or to a new one with this name. The TV has to be on, with AirTV open.
    func chooseProfile(id: String?, name: String?, done: @escaping (Error?) -> Void) {
        Work.attempt({
            try self.recognise()
            let answer = try self.ask("profile.set", Message.ProfileSet(id: id, name: name), for: Message.ProfileDone.self)
            Work.main {
                // The TV ends this connection, because whatever is still on its way belongs to the old profile.
                self.isRecognised = false
                self.sending += 1
                self.session.close()
                self.remember { ($0.profile, $0.group, $0.synced, $0.sent, $0.trakt) = (answer.profile, nil, nil, nil, nil) }
                self.state = nil
            }
            try self.recognise()
        }) { (result: Result<Void, Error>) in
            if case .failure(let error) = result { return done(error) }
            self.power = .ready
            self.log("chose a profile")
            Change.tv.post()
            done(nil)
        }
    }

    // MARK: Messages from the TV

    private func receive(_ type: String, _ body: [String: Any]) {
        switch type {
        case "state":
            if let new = Self.value(Message.State.self, body) { read(new) }
        case "started":
            // The video that is being replaced can still report too.
            if let started = Self.value(Message.Started.self, body), started.file == startingFile { finish(.success(started)) }
        case "failed":
            let failed = Self.value(Message.Failed.self, body)
            if failed == nil || failed?.file == startingFile { finish(.failure(.refused(failed?.reason ?? "unknown"))) }
        case "positions":
            if let new = Self.value(Message.Positions.self, body), Model.shared.merge(new.records) { TraktAccount.shared.sync(after: 5) }
        case "upnext":
            if let new = Self.value(UpNextList.self, body) { Model.shared.merge(new) }
        case "local":
            if let new = Self.value(LocalLibrary.Message.self, body) { Model.shared.merge(local: new.entries) }
        case "addons":
            if let new = Self.value(AddonList.Message.self, body) { Addons.shared.merge(new.entries) }
        case "trakt":
            if let new = Self.value(Message.TraktState.self, body) {
                remember { $0.trakt = new.signedIn }
                Change.tv.post()
            }
        case "profiles":
            guard isRecognised, let new = Self.value(Message.Profiles.self, body) else { return }
            remember { ($0.profiles, $0.profile, $0.group) = (new.profiles, new.profile, new.group) }
            Change.tv.post()
        case "refresh":
            Model.shared.pullToRefresh {
                self.sendPositions()
                self.libraryChanged()
            }
        default: break
        }
    }

    private func read(_ new: Message.State) {
        // Small differences are only the time the message took.
        let isSmooth = new.status == "playing" && state?.status == "playing" && state?.file == new.file && abs(new.position - livePosition) < 1
        var new = new
        if new.status == "playing" {
            new.position += Self.readingAge
            if isSmooth { new.position = livePosition + (new.position - livePosition) * 0.3 }
        }
        (state, stateRead) = (new, Date())
        Model.shared.learn(from: new)
        TraktAccount.shared.watch()
        Change.tv.post()
    }

    func explain(_ error: Error) -> String {
        guard let error = error as? LinkError else { return error.localizedDescription }
        switch error {
        case .refused("notOpen"): return "Open AirTV on \(name), then try again."
        case .refused("off"): return "\(name) is off. Switch it on, or add its network address in Settings, under TV, so that this device can wake it."
        case .refused("stayedOff"): return "\(name) did not switch on."
        case .refused(let code) where code.hasPrefix("open "): return "\(name) could not open AirTV. If it no longer opens there by hand either, install it again."
        case .refused(let code) where code.hasPrefix("403"): return "The TV did not give permission. Try again, and choose Accept on the TV."
        case .refused("format"): return "The TV could not play this video."
        case .refused("link"), .refused("torbox"): return "The TV could not reach this video at TorBox. Try again in a moment."
        case .refused("gone"): return "This video is no longer in TorBox."
        case .refused("noKey"): return "The TV does not have your TorBox key yet. Try again in a moment."
        case .refused("noProfile"): return "Choose your profile on \(name) first, in Settings, under TV."
        case .refused("profile"): return "That profile is no longer on \(name), or there are eight already."
        case .refused("busy"): return "Someone else is watching on \(name)."
        case .refused("notPaired"): return "\(name) no longer knows this device. Forget the TV in Settings, then add it again."
        case .refused("version"): return "Update AirTV on the TV and on this device."
        case .refused("codeExpired"): return "That code is no longer in use. Start again for a new one."
        case .refused("appClosed"): return "Open AirTV on \(name), then try again."
        case .refused("wrongCode"): return "That code is not right."
        case .identityChanged: return "This is not the TV you paired with. If AirTV was installed again there, forget the TV in Settings and add it again."
        default: return "\(name) did not answer."
        }
    }

    private func log(_ text: String) { EventLog.shared.add("TV: \(text)") }
}
