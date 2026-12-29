import Foundation

/// The Trakt account: signing in, and keeping its history and AirTV's in step. It follows the main app's `TraktStore`.
/// Everything is kept on the main thread. An exchange waits for many answers, so it runs in the background and asks from there.
final class TraktAccount {
    static let shared = TraktAccount()

    /// What plays on this iPad, while a player is open.
    struct Playing {
        var file: FileID
        var position: Double
        var duration: Double
        var isPlaying: Bool
    }

    private(set) var clientID = Keychain.text("traktClient") ?? Kept.load()?.keys?.traktClientID ?? ""
    private(set) var name = UserDefaults.standard.string(forKey: "traktName") ?? Kept.load()?.trakt?.account ?? ""
    /// The code to enter on Trakt's site while signing in.
    private(set) var code: TraktCode?
    private(set) var isSyncing = false
    private(set) var synced: Date?
    private(set) var problem: String?
    private var tokens = Keychain.data("trakt").flatMap { try? JSONDecoder().decode(TraktTokens.self, from: $0) }
    /// Asked for the place of the open player.
    var playing: (() -> Playing?)? { didSet { if playing != nil { watch() } } }

    private var state: TraktState
    private let stateFile = SavedFile<TraktState>("trakt")
    private var live = TraktLive()
    private var planned: (timer: Timer, time: Date)?
    private var wantsMore = false
    private var waits = false
    private var syncing: Job?
    private var signing: Job?
    private var watcher: Timer?
    private var isTelling = false
    private var tellAgain = Date.distantPast
    /// Each sign-in can be renewed only once, so two renewals never run beside each other.
    private let renewing = NSLock()

    private static let readAllAfter: TimeInterval = 7 * 24 * 60 * 60
    private static let returnAfter: TimeInterval = 5 * 60
    private static let renewBefore: TimeInterval = 60 * 60
    private static let upcomingLookups = 40
    private static let releaseLife = 24 * 60 * 60 * 1000.0
    /// The Movie Database's day can be earlier than Trakt's moment.
    private static let releaseSlack = 7 * 24 * 60 * 60 * 1000.0
    private static let upNextLife = 60 * 60 * 1000.0
    private static let lookEvery: TimeInterval = 2
    private static let lookAgainAfter: TimeInterval = 30

    var isSignedIn: Bool { tokens != nil }

    private init() {
        if let saved = stateFile.load() { state = saved } else {
            state = TraktState()
            if let told = Kept.load()?.trakt?.told { state.restore(told) }
        }
    }

    private func client(_ id: String, _ job: Job) -> TraktClient {
        TraktClient(clientID: id, send: { request, token in
            try job.check()
            return try Self.send(request, token, id)
        }, wait: { pause in
            // In short steps, so that it can be called off.
            let end = Date().addingTimeInterval(pause)
            while Date() < end {
                try job.check()
                Thread.sleep(forTimeInterval: min(0.5, max(0, end.timeIntervalSinceNow)))
            }
            try job.check()
        })
    }

    // MARK: Signing in

    struct NoSignIn: LocalizedError {
        var errorDescription: String? { "Trakt did not sign you in, or the code has expired. Try again." }
    }

    func signIn(_ text: String, done: @escaping (Error?) -> Void) {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        approve(id, done) { client, tokens in
            let user = (try? client.userName(tokens.access)) ?? ""
            return {
                self.clientID = id
                Keychain.set(id, for: "traktClient")
                self.keep(tokens)
                // The same account carries on with what it was told before.
                if user.isEmpty || user != self.name {
                    self.state = TraktState()
                    Model.shared.forgetUpNext()
                }
                (self.name, self.problem) = (user, nil)
                UserDefaults.standard.set(user, forKey: "traktName")
                self.log("signed in")
                self.sync(after: 0)
            }
        }
    }

    /// The TV gets a sign-in of its own, because each one can be renewed by one device only.
    func signInTV(done: @escaping (Error?) -> Void) {
        let id = clientID
        approve(id, done) { _, tokens in { TV.shared.setTrakt(tokens, clientID: id) } }
    }

    /// Shows a code, and waits until it has been entered on Trakt's site. `use` runs in the background, and what it returns on the main thread.
    private func approve(_ id: String, _ done: @escaping (Error?) -> Void, then use: @escaping (TraktClient, TraktTokens) -> () -> Void) {
        cancelSignIn()
        let job = Job()
        signing = job
        let client = self.client(id, job)
        Work.attempt({ () -> () -> Void in
            let code = try client.code()
            Work.main {
                guard !job.isCancelled else { return }
                self.code = code
                Change.trakt.post()
            }
            guard let tokens = try client.tokens(for: code) else { throw NoSignIn() }
            return use(client, tokens)
        }) { result in
            guard !job.isCancelled else { return }
            (self.code, self.signing) = (nil, nil)
            switch result {
            case .success(let finish):
                finish()
                done(nil)
            case .failure(let error): done(error)
            }
            Change.trakt.post()
        }
    }

    func cancelSignIn() {
        signing?.cancel()
        (signing, code) = (nil, nil)
    }

    /// The Client ID stays, so that signing in again is quick.
    func signOut() {
        let (id, old) = (clientID, tokens)
        forgetAccount()
        log("signed out")
        if let old { Work.run({ self.client(id, Job()).signOut(old) }) }
    }

    private func forgetAccount() {
        stop()
        keep(nil)
        live = TraktLive()
        (name, synced, state, problem) = ("", nil, TraktState(), nil)
        UserDefaults.standard.removeObject(forKey: "traktName")
        stateFile.delete()
        Model.shared.forgetUpNext()
        Change.trakt.post()
    }

    private func stop() {
        planned?.timer.invalidate()
        planned = nil
        syncing?.cancel()
        wantsMore = false
    }

    func clear() {
        cancelSignIn()
        if isSignedIn { signOut() } else { forgetAccount() }
        clientID = ""
        Keychain.set(nil as String?, for: "traktClient")
    }

    private func keep(_ new: TraktTokens?) {
        tokens = new
        Keychain.set(new.flatMap { try? JSONEncoder().encode($0) }, for: "trakt")
    }

    // MARK: A file with settings

    /// The account, and what Trakt has been told. The sign-in itself stays on this device.
    var known: (account: String, told: [String: Double])? { name.isEmpty ? nil : (name, state.told) }

    /// Another Client ID needs a new sign-in, which carries on with the same account.
    func restore(clientID new: String?, _ given: (account: String, told: [String: Double])?) {
        if let new, new != clientID {
            cancelSignIn()
            if let old = tokens {
                let id = clientID
                stop()
                keep(nil)
                (live, synced, problem) = (TraktLive(), nil, TraktFailure.signedOut.localizedDescription)
                Work.run({ self.client(id, Job()).signOut(old) })
            }
            clientID = new
            Keychain.set(new, for: "traktClient")
        }
        if let given, !given.account.isEmpty, name == given.account || name.isEmpty && !isSignedIn {
            name = given.account
            UserDefaults.standard.set(name, forKey: "traktName")
            var new = state
            new.restore(given.told)
            remember(new)
        }
        Change.trakt.post()
    }

    // MARK: Keeping in step

    /// The app is on the screen again.
    func returned() {
        if synced.map({ Date().timeIntervalSince($0) > Self.returnAfter }) ?? true { sync(after: 2) }
        watch()
    }

    /// Several reasons to sync within a few seconds lead to one.
    func sync(after delay: Double) {
        guard isSignedIn else { return }
        let time = Date().addingTimeInterval(delay)
        if let planned, planned.time <= time { return }
        planned?.timer.invalidate()
        planned = (Timer.scheduledTimer(withTimeInterval: max(0.01, delay), repeats: false) { [weak self] _ in
            self?.planned = nil
            self?.start()
        }, time)
    }

    private func start() {
        guard syncing == nil else { return wantsMore = true }
        // Until every title has been looked up, some files cannot be told apart from unknown ones. That ends with a sync.
        guard isSignedIn, Titles.shared.isReady, Titles.shared.waiting == 0 else { return }
        let job = Job()
        (syncing, isSyncing) = (job, true)
        Change.trakt.post()
        // Closing a video is often followed by leaving the app.
        let release = Background.hold { job.cancel() }
        Work.attempt({ try self.exchange(job) }) { result in
            release()
            (self.syncing, self.isSyncing) = (nil, false)
            if !job.isCancelled {
                switch result {
                case .success: (self.synced, self.problem) = (Date(), nil)
                case .failure(TraktFailure.signedOut):
                    self.log("signed out by Trakt")
                    self.keep(nil)
                    self.problem = TraktFailure.signedOut.localizedDescription
                case .failure(let error):
                    self.problem = error.localizedDescription
                    self.log("failed, \(Self.word(error))")
                }
            }
            Change.trakt.post()
            if self.wantsMore { self.sync(after: 1) } else if self.waits { self.sync(after: TraktMerge.othersFirst / 1000) }
            (self.wantsMore, self.waits) = (false, false)
        }
    }

    private func exchange(_ job: Job) throws {
        let (old, id, ending) = Work.main { (state, clientID, playing?() == nil && !TV.shared.isPlaying ? live.ending : nil) }
        let client = self.client(id, job)
        var new = old
        let everything = new.allRead.map { Date().timeIntervalSince($0) > Self.readAllAfter } ?? true
        var token = try access(client)
        // The place where a video was left has to be there before places are read.
        if let step = ending {
            try? client.show(step, token)
            Work.main { live.told(step, at: Date()) }
            new.told(step, at: Date())
        }
        let before = new
        do {
            try client.update(&new, token, everything: everything)
        } catch TraktFailure.signedOut {
            // The token can also end early.
            token = try access(client, renew: true)
            new = before
            try client.update(&new, token, everything: everything)
        }
        try job.check()
        func remember() { Work.main { if self.isSignedIn, !job.isCancelled { self.remember(new) } } }
        remember()
        defer { remember() }
        try readUpNext(client, &new, token, job)

        let (catalogue, links) = Work.main { (Titles.shared.catalogue, Array(Model.shared.linkVideos.values)) }
        let merge = TraktMerge(catalogue, links: links)
        let (positions, knowsNext) = Work.main { (Model.shared.positions, Model.shared.upNext.episodes != nil) }
        let records = merge.fromTrakt(new, positions, knowsNext: knowsNext)
        try job.check()
        let news = Work.main { () -> TraktNews in
            let (model, tv) = (Model.shared, TV.shared)
            if model.merge(records) { tv.sendAllPositions() }
            let busy = [playing?()?.file.description, tv.isPlaying ? tv.state?.file : nil].compactMap { $0 }
            let (own, all) = (ThisDevice.name, tv.all)
            // The TV tells Trakt itself when it is signed in. A device that is not known here can do so too, so it goes first.
            return merge.toTrakt(new, model.positions, playing: Set(busy), now: nowInMilliseconds) { device in
                device != own && all.allSatisfy { $0.name != device || $0.trakt == true }
            }
        }
        try client.tell(news, &new, token)
        // A play from here moves its show on.
        if !news.plays.isEmpty { try readUpNext(client, &new, token, job, always: true) }
        Work.main { waits = news.isWaiting }
        if !records.isEmpty || !news.isEmpty {
            log("\(records.count) records taken in. Sent \(news.plays.count) plays and \(news.progress.count) places, removed \(news.removed.count) places")
        }
    }

    /// Reads Up Next when it can have changed. Without an answer, the last list stays, and everything else goes on.
    private func readUpNext(_ client: TraktClient, _ state: inout TraktState, _ token: String, _ job: Job, always: Bool = false) throws {
        let (titles, now) = (Titles.shared, nowInMilliseconds)
        let (list, started) = Work.main { (Model.shared.upNext, Model.shared.startedShows) }
        guard always || list.episodes == nil || now - list.read > Self.upNextLife || state.upNextFor != state.changes else { return }
        do {
            var episodes = try client.upNext(token)
            // An earlier episode that was played last decides what comes next.
            var isComplete = true
            let last = state.lastPlays
            for index in episodes.indices {
                let next = episodes[index]
                guard let play = last[next.show], play.place.isBefore(next.place) else { continue }
                switch EpisodeLookup.nextResult(next.title, play.place, using: titles) {
                case .known(let after): episodes[index] = next.overridden(by: play, after: after)
                case .unknown: isComplete = false
                }
                try job.check()
            }
            // Shows that Trakt does not list, but that were gone back to.
            let gone = try dropped(client, token, job)
            for show in state.returns(besides: Set(episodes.map(\.show)), started: started, dropped: gone, now: now).prefix(Positions.continueLimit) {
                try job.check()
                let id = TitleID(.show, show.show)
                guard case .known(let after) = EpisodeLookup.nextResult(id, show.play.place, using: titles), let name = titles.learn(id)?.name else {
                    isComplete = false
                    continue
                }
                if let next = show.next(name, after: after) { episodes.append(next) }
            }
            // Shows without another episode that is out: the next one is shown with its date.
            let coming = try upcoming(client, &state, token, job, besides: episodes, dropped: gone, now: now)
            episodes += coming
            let known = Work.main { Set(titles.catalogue.cards.compactMap { $0.summary?.id }) }
            // Only the newest ones fit on the shelf.
            let missing = episodes.indices.filter { !known.contains(episodes[$0].title) }.sorted { episodes[$0].time > episodes[$1].time }
            for index in missing.prefix(Positions.continueLimit) { episodes[index].backdrop = titles.learn(episodes[index].title)?.backdrop }
            try job.check()
            Work.main { if Model.shared.merge(UpNextList(episodes: episodes, read: now)) { TV.shared.sendUpNext() } }
            // Asked again at the next sync when The Movie Database did not answer.
            state.upNextFor = isComplete ? state.changes : nil
            log("Up Next has \(episodes.count) shows, \(missing.count) not in the library, \(coming.count) not out yet")
        } catch {
            try job.check()
            log("Up Next could not be read, \(Self.word(error))")
        }
    }

    /// The next episodes of shows that have been watched as far as they are out. Only those that can fit on the shelf are looked up.
    private func upcoming(
        _ client: TraktClient, _ state: inout TraktState, _ token: String, _ job: Job, besides episodes: [UpNextEpisode], dropped: [Int: Double], now: Double
    ) throws -> [UpNextEpisode] {
        let titles = Titles.shared
        let times = episodes.map(\.time).sorted(by: >)
        let oldest = times.count >= Positions.continueLimit ? times[Positions.continueLimit - 1] : 0
        var (all, releases): ([UpNextEpisode], [String: TraktState.KnownRelease]) = ([], [:])
        for show in state.caughtUp(besides: Set(episodes.map(\.show)), dropped: dropped).prefix(Self.upcomingLookups) where show.play.time >= oldest {
            guard all.count < Positions.continueLimit else { break }
            try job.check()
            let id = TitleID(.show, show.show)
            // Most shows are over, or their next episode is not listed yet.
            guard case .known(let after?) = EpisodeLookup.nextResult(id, show.play.place, using: titles), let name = titles.learn(id)?.name else { continue }
            let day = titles.episodeList(id, season: after.season)?.first { $0.number == after.episode }?.aired
            // Long out, so Trakt counts the episodes of this show in another way.
            if let day, day < String(TraktClient.text(now - Self.releaseSlack).prefix(10)) { continue }
            let key = TraktItem(title: id, place: after).key
            var known = state.releases?[key]
            if known.map({ now - $0.read > Self.releaseLife }) ?? true {
                do { known = .init(time: try client.release(show.show, after, token), read: now) } catch {
                    try job.check()
                    log("a release date could not be read, \(Self.word(error))")
                }
            }
            if let known { releases[key] = known }
            guard let release = Release.upcoming(time: known?.time, day: day, now: now) else { continue }
            all.append(UpNextEpisode(show: show.show, name: name, season: after.season, episode: after.episode, time: show.play.time, added: true, release: release))
        }
        state.releases = releases
        return all
    }

    /// Up Next does not depend on this answer, so it goes on without one.
    private func dropped(_ client: TraktClient, _ token: String, _ job: Job) throws -> [Int: Double] {
        do { return try client.dropped(token) } catch {
            try job.check()
            log("dropped shows could not be read, \(Self.word(error))")
            return [:]
        }
    }

    private func remember(_ new: TraktState) {
        guard new != state else { return }
        state = new
        let file = stateFile
        Work.run({ file.save(new) })
    }

    private func access(_ client: TraktClient, renew: Bool = false) throws -> String {
        renewing.lock()
        defer { renewing.unlock() }
        guard let old = Work.main({ tokens }) else { throw TraktFailure.signedOut }
        if !renew, old.expires.timeIntervalSinceNow > Self.renewBefore { return old.access }
        // A renewal is kept even when the sync around it is called off, because the old one works only once.
        let new = try self.client(client.clientID, Job()).renewed(old)
        try Work.main {
            guard tokens == old else { throw CancellationError() }
            keep(new)
        }
        return new.access
    }

    // MARK: Playing now

    /// The player closed, and its last place has been saved.
    func closed() {
        playing = nil
        sync(after: 1)
    }

    /// Another device carries on with the video, and tells Trakt about it from there on.
    func handedOver() { live.handedOver() }

    /// Follows what plays here or on the TV, for as long as something does.
    func watch() {
        guard isSignedIn, watcher == nil, playing != nil || TV.shared.isPlaying || live.shown != nil else { return }
        watcher = Timer.scheduledTimer(withTimeInterval: Self.lookEvery, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            guard self.isSignedIn, self.playing != nil || TV.shared.isPlaying || self.live.shown != nil else {
                timer.invalidate()
                return self.watcher = nil
            }
            self.tellWhatPlays()
        }
    }

    private func tellWhatPlays() {
        // One thing at a time, because Trakt allows one change each second. A TV that is loading will play again in a moment.
        let tv = TV.shared
        guard syncing == nil, !isTelling, Date() > tellAgain, tv.state?.status != "loading", tv.state?.status != "buffering" else { return }
        let here = playing?()
        if tv.isPlaying, tv.paired?.trakt == true, here?.isPlaying != true { return live.handedOver() }
        guard let step = live.look(look(here), at: Date()) else { return }
        isTelling = true
        let client = self.client(clientID, Job())
        Work.attempt({ try client.show(step, try self.access(client)) }) { result in
            self.isTelling = false
            switch result {
            case .success:
                self.live.told(step, at: Date())
                var new = self.state
                new.told(step, at: Date())
                self.remember(new)
            case .failure(let error):
                self.tellAgain = Date().addingTimeInterval(Self.lookAgainAfter)
                self.log("could not show what plays, \(Self.word(error))")
            }
        }
    }

    private func look(_ here: Playing?) -> TraktLive.Look? {
        let tv = TV.shared
        var now: Playing?
        if let here, here.isPlaying { now = here } else if let state = tv.state, state.status == "playing", let file = state.file.flatMap(FileID.init) {
            now = Playing(file: file, position: tv.livePosition, duration: state.duration, isPlaying: true)
        }
        guard let now, now.duration > 0, let item = TraktMerge.item(for: now.file, in: Titles.shared.catalogue) else { return nil }
        return .init(item: item, position: now.position, duration: now.duration)
    }

    // MARK: Sending

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        return URLSession(configuration: settings)
    }()

    private static func base(_ isSignIn: Bool) -> URL {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["AIRTV_TRAKT"], let url = URL(string: text) { return url }
        #endif
        return URL(string: isSignIn ? "https://auth.trakt.tv" : "https://api.trakt.tv")!
    }

    private static func send(_ request: TraktRequest, _ token: String?, _ clientID: String) throws -> TraktReply {
        var address = base(request.isSignIn).adding(path: request.path)
        if !request.query.isEmpty { address.add(queryItems: request.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var call = URLRequest(url: address)
        (call.httpMethod, call.httpBody) = (request.method, request.body)
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.setValue("2", forHTTPHeaderField: "trakt-api-version")
        call.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        if let token { call.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? session.answer(to: call) else { throw TraktFailure.noAnswer }
        let http = response as? HTTPURLResponse
        return TraktReply(status: http?.statusCode ?? 0, data: data, retryAfter: (http?.allHeaderFields["Retry-After"] as? String).flatMap(Double.init))
    }

    private static func word(_ error: Error) -> String { (error as? TraktFailure).map { "\($0)" } ?? "error" }
    private func log(_ text: String) { EventLog.shared.add("Trakt: \(text)") }
}
