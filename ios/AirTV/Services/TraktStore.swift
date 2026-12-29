import SwiftUI

/// The Trakt account: signing in, and keeping its history and AirTV's in step.
@MainActor
@Observable
final class TraktStore {
    /// The one of the profile on the screen.
    static var shared: TraktStore { Homes.shared.current.trakt }
    @ObservationIgnored private let home: Home

    private(set) var clientID: String
    private(set) var name: String
    /// The code to enter on Trakt's site while signing in.
    private(set) var code: TraktCode?
    private(set) var isSyncing = false
    private(set) var synced: Date?
    private(set) var problem: String?
    private var tokens: TraktTokens?

    /// The video open on this device. Its place is sent when it is closed.
    @ObservationIgnored private(set) weak var session: PlayerSession?
    @ObservationIgnored private var live = TraktLive()
    @ObservationIgnored private var couldShow = true
    @ObservationIgnored private var waits = false
    @ObservationIgnored private var watching: Task<Void, Never>?

    @ObservationIgnored private var state: TraktState
    @ObservationIgnored private let stateFile: SavedFile<TraktState>
    @ObservationIgnored private var planned: (task: Task<Void, Never>, time: Date)?
    @ObservationIgnored private var wantsMore = false
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var signing: Task<Void, Error>?

    /// All plays are read again after a week, which finds what was removed or added with an old date.
    private static let readAllAfter: TimeInterval = 7 * 24 * 60 * 60
    private static let returnAfter: TimeInterval = 5 * 60
    private static let renewBefore: TimeInterval = 60 * 60
    /// Shows that are looked up at most to find what is not out yet.
    private static let upcomingLookups = 40
    /// Release dates can move, so they are read again after a day.
    private static let releaseLife = 24 * 60 * 60 * 1000.0
    /// The Movie Database's day can be earlier than Trakt's moment.
    private static let releaseSlack = 7 * 24 * 60 * 60 * 1000.0
    /// New episodes come out without anything changing in the account.
    private static let upNextLife: Double = 60 * 60 * 1000
    private static let lookEvery: TimeInterval = 2
    /// After Trakt could not be told what plays.
    private static let lookAgainAfter: TimeInterval = 30

    var isSignedIn: Bool { tokens != nil }

    init(_ home: Home) {
        self.home = home
        clientID = Keychain.text(home.secret("traktClient")) ?? ""
        name = UserDefaults.standard.string(forKey: home.choice("traktName")) ?? ""
        tokens = Keychain.data(home.secret("trakt")).flatMap { try? JSONDecoder().decode(TraktTokens.self, from: $0) }
        stateFile = home.file("trakt")
        state = stateFile.load() ?? TraktState()
    }

    /// For looking up titles. Nil while signed out.
    var finder: TraktClient? { isSignedIn ? client : nil }

    private var client: TraktClient { TraktClient(clientID: clientID, send: Self.sender(clientID)) }

    // MARK: Signing in

    func signIn(_ text: String) async throws {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = TraktClient(clientID: id, send: Self.sender(id))
        try await approve(client) { [self] tokens in
            clientID = id
            Keychain.set(id, for: home.secret("traktClient"))
            keep(tokens)
            let user = (try? await client.userName(tokens.access)) ?? ""
            // The same account carries on with what it was told before.
            if user.isEmpty || user != name {
                state = TraktState()
                home.app.forgetUpNext()
            }
            (name, problem) = (user, nil)
            UserDefaults.standard.set(user, forKey: home.choice("traktName"))
            log("Trakt: signed in")
            watch()
            sync(after: 0)
        }
    }

    /// The TV gets a sign-in of its own, because each one can be renewed by one device only.
    func signInTV() async throws {
        try await approve(client) { [clientID, home] in home.tv.setTrakt($0, clientID: clientID) }
        log("Trakt: TV signed in")
    }

    func signOutTV() { home.tv.setTrakt(nil, clientID: "") }

    /// Shows a code, then waits until it has been entered on Trakt's site.
    private func approve(_ client: TraktClient, then use: @escaping (TraktTokens) async -> Void) async throws {
        cancelSignIn()
        let task = Task {
            defer { if !Task.isCancelled { code = nil } }
            let new = try await client.code()
            try Task.checkCancellation()
            code = new
            guard let tokens = try await client.tokens(for: new) else { throw SignInFailure() }
            try Task.checkCancellation()
            await use(tokens)
        }
        signing = task
        try await task.value
    }

    #if os(tvOS)
    /// The Apple TV's own sign-in, made on a paired iPad or iPhone. Without tokens, it signs out.
    func use(_ given: Message.TraktSet) {
        guard !given.access.isEmpty else {
            if isSignedIn { signOut() }
            return
        }
        clientID = given.clientId
        Keychain.set(clientID, for: home.secret("traktClient"))
        keep(TraktTokens(access: given.access, refresh: given.refresh, expires: .now.addingTimeInterval(given.expiresIn)))
        (state, problem) = (TraktState(), nil)
        log("Trakt: signed in")
        watch()
        sync(after: 0)
        accountChanged()
    }

    #endif

    // MARK: A file with settings

    /// The account, and what Trakt has been told. The sign-in itself stays on this device, because it can be renewed by one device only.
    var known: (account: String, told: [String: Double])? { name.isEmpty ? nil : (name, state.told) }

    /// Takes in the Client ID and the account of a file. Another Client ID needs a new sign-in, which carries on with the same account.
    func restore(clientID new: String?, _ given: (account: String, told: [String: Double])?) {
        if let new, new != clientID {
            cancelSignIn()
            if let old = tokens {
                let before = client
                planned?.task.cancel()
                syncing?.cancel()
                planned = nil
                keep(nil)
                accountChanged()
                live = TraktLive()
                synced = nil
                problem = TraktFailure.signedOut.localizedDescription
                Task { await before.signOut(old) }
                log("Trakt: signed out, for another Client ID")
            }
            clientID = new
            Keychain.set(new, for: home.secret("traktClient"))
        }
        guard let given, !given.account.isEmpty, name == given.account || name.isEmpty && !isSignedIn else { return }
        name = given.account
        UserDefaults.standard.set(name, forKey: home.choice("traktName"))
        var new = state
        new.restore(given.told)
        remember(new)
    }

    /// Another device carries on with the video, and tells Trakt about it from there on.
    func handedOver() { live.handedOver() }

    /// Paired devices leave telling Trakt to an Apple TV that is signed in.
    private func accountChanged() {
        #if os(tvOS)
        home.tv.traktChanged()
        #endif
    }

    private struct SignInFailure: LocalizedError {
        var errorDescription: String? { "Trakt did not sign you in, or the code has expired. Try again." }
    }

    func cancelSignIn() {
        signing?.cancel()
        signing = nil
        code = nil
    }

    /// The Client ID stays, so that signing in again is quick.
    func signOut() {
        let (client, old) = (client, tokens)
        forgetAccount()
        problem = nil
        log("Trakt: signed out")
        if let old { Task { await client.signOut(old) } }
    }

    private func forgetAccount() {
        planned?.task.cancel()
        syncing?.cancel()
        planned = nil
        keep(nil)
        accountChanged()
        live = TraktLive()
        (name, synced, state) = ("", nil, TraktState())
        UserDefaults.standard.removeObject(forKey: home.choice("traktName"))
        stateFile.delete()
        home.app.forgetUpNext()
    }

    func clear() {
        cancelSignIn()
        if isSignedIn { signOut() } else { forgetAccount() }
        clientID = ""
        problem = nil
        Keychain.set(nil as String?, for: home.secret("traktClient"))
    }

    private func keep(_ new: TraktTokens?) {
        tokens = new
        Keychain.set(new.flatMap { try? JSONEncoder().encode($0) }, for: home.secret("trakt"))
    }

    // MARK: Keeping in step

    /// Call when the app comes back on screen.
    func returned() {
        if synced.map({ Date.now.timeIntervalSince($0) > Self.returnAfter }) ?? true { sync(after: 2) }
    }

    /// Several reasons to sync within a few seconds lead to one.
    func sync(after delay: Double) {
        guard isSignedIn else { return }
        let time = Date.now + delay
        if let planned, planned.time <= time { return }
        planned?.task.cancel()
        let task = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            planned = nil
            start()
        }
        planned = (task, time)
    }

    private func start() {
        guard syncing == nil else { return wantsMore = true }
        syncing = Task { await finishSync() }
    }

    /// Brings AirTV's watch positions and Trakt's history in step now, and waits until that exchange has finished.
    /// Pulling to refresh uses this, so that Continue Watching shows what was watched elsewhere as soon as the pull
    /// returns. A sync that is already running is waited for first, then a fresh one runs, because the running one
    /// may have read the positions before the change that prompted this pull.
    ///
    /// Returns at once while signed out. It also returns without syncing while the titles are still being looked up
    /// (see `run`): no records can be matched before that, and the title lookup starts a sync by itself once it is
    /// done (`TitleStore.arrange`). A short check is scheduled so that a pull is not lost if the lookup stops.
    func syncNow() async {
        guard isSignedIn else { return }
        planned?.task.cancel()
        planned = nil
        // Another sync can be started while this one waits for its turn, so wait for every one that runs.
        while let running = syncing {
            _ = await running.value
        }
        // A run above may have planned a follow-up, and callers during the wait may have queued another one: the fresh
        // exchange below replaces them.
        planned?.task.cancel()
        planned = nil
        wantsMore = false
        guard isSignedIn else { return }
        guard home.titles.isReady, home.titles.waiting == 0 else {
            sync(after: 5)
            return
        }
        let task = Task { await finishSync() }
        syncing = task
        await task.value
    }

    /// One full exchange, with the app kept alive while it runs, then whatever the run asked for.
    private func finishSync() async {
        // Closing a video is often followed by leaving the app.
        let background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.syncing?.cancel() }
        isSyncing = true
        await run()
        isSyncing = false
        syncing = nil
        UIApplication.shared.endBackgroundTask(background)
        if wantsMore {
            wantsMore = false
            sync(after: 1)
        } else if waits {
            waits = false
            sync(after: TraktMerge.othersFirst / 1000)
        }
    }

    private func run() async {
        // Until every title has been looked up, some files cannot be told apart from unknown ones.
        guard isSignedIn, home.titles.isReady, home.titles.waiting == 0 else { return }
        do {
            try await exchange()
            (synced, problem) = (.now, nil)
        } catch is CancellationError {
            return
        } catch TraktFailure.signedOut {
            guard !Task.isCancelled else { return }
            log("Trakt: signed out by Trakt")
            keep(nil)
            accountChanged()
            problem = TraktFailure.signedOut.localizedDescription
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
            log("Trakt: failed, \((error as? TraktFailure).map { "\($0)" } ?? "error")")
        }
    }

    private func exchange() async throws {
        let client = client
        var new = state
        let everything = new.allRead.map { Date.now.timeIntervalSince($0) > Self.readAllAfter } ?? true
        var token = try await access(client)
        // The place where a video was left has to be there before places are read.
        if session == nil, !home.tv.isPlaying, let step = live.ending {
            try? await client.show(step, token)
            live.told(step, at: .now)
            new.told(step, at: .now)
        }
        do {
            try await client.update(&new, token, everything: everything)
        } catch TraktFailure.signedOut {
            // The token can also end early.
            token = try await access(client, renew: true)
            new = state
            try await client.update(&new, token, everything: everything)
        }
        try Task.checkCancellation()
        remember(new)

        defer { if isSignedIn { remember(new) } }
        try await readUpNext(client, &new, token)
        let catalogue = home.titles.catalogue
        let links = Array(home.stremio.videos.values)
        let merge = await Task.detached(priority: .utility) { TraktMerge(catalogue, links: links) }.value
        let records = merge.fromTrakt(new, home.app.positions, knowsNext: home.app.upNext.episodes != nil)
        if home.app.merge(records) { home.tv.sendAllPositions() }

        var busy = [session?.video.id.description, home.tv.isPlaying ? home.tv.state?.file : nil].compactMap(\.self)
        #if os(iOS)
        busy += OtherDevices.shared.playing.compactMap(\.state?.file)
        #endif
        let (own, tvs) = (ThisDevice.name, home.tv.allPaired)
        // This device never waits for itself. The TV tells Trakt itself when it is signed in, and another device is
        // left ten minutes; when this device does not know a TV or the other device, it cannot know they will tell
        // Trakt, so it waits too (the TV's own play from about the same time is seen and not added twice).
        let news = merge.toTrakt(new, home.app.positions, playing: Set(busy), now: Date.now.timeIntervalSince1970 * 1000) { device in
            device != own && tvs.allSatisfy { $0.name != device || $0.trakt == true }
        }
        try await client.tell(news, &new, token)
        // A play from here moves its show on.
        if !news.plays.isEmpty { try await readUpNext(client, &new, token, always: true) }
        waits = news.isWaiting
        if !records.isEmpty || !news.isEmpty {
            log("Trakt: \(records.count) records taken in. Sent \(news.plays.count) plays and \(news.progress.count) places, removed \(news.removed.count) places")
        }
    }

    /// Reads Up Next when it can have changed. Without an answer, the last list stays, and everything else goes on.
    private func readUpNext(_ client: TraktClient, _ state: inout TraktState, _ token: String, always: Bool = false) async throws {
        let (app, titles, now) = (home.app, home.titles, (Date.now.timeIntervalSince1970 * 1000).rounded())
        let isOld = app.upNext.episodes == nil || now - app.upNext.read > Self.upNextLife
        guard always || isOld || state.upNextFor != state.changes else { return }
        do {
            var episodes = try await client.upNext(token)
            // An earlier episode that was played last decides. What follows it is found as by the player's Next episode button.
            var isComplete = true
            let last = state.lastPlays
            for index in episodes.indices {
                let next = episodes[index]
                guard let play = last[next.show], play.place.isBefore(next.place) else { continue }
                switch await EpisodeLookup.nextResult(next.title, play.place, using: titles) {
                case .known(let after): episodes[index] = next.overridden(by: play, after: after)
                case .unknown: isComplete = false
                }
            }
            // Shows that Trakt does not list, but that were gone back to: finished ones, and ones with a later episode left partway.
            let gone = try await dropped(client, token)
            for show in state.returns(besides: Set(episodes.map(\.show)), started: app.startedShows, dropped: gone, now: now).prefix(Positions.continueLimit) {
                let id = TitleID(.show, show.show)
                guard case .known(let after) = await EpisodeLookup.nextResult(id, show.play.place, using: titles), let name = await titles.learn(id)?.name else {
                    isComplete = false
                    continue
                }
                if let next = show.next(name, after: after) { episodes.append(next) }
            }
            // Shows without another episode that is out: the next one is shown with its date.
            let coming = try await upcoming(client, &state, token, besides: episodes, dropped: gone, now: now)
            episodes += coming
            let changed = episodes.count { $0.listed != nil }
            let added = episodes.count { $0.added == true }
            let known = Set(titles.catalogue.cards.compactMap { $0.summary?.id })
            // Only the newest ones fit on the shelf.
            let missing = episodes.indices.filter { !known.contains(episodes[$0].title) }.sorted { episodes[$0].time > episodes[$1].time }
            for index in missing.prefix(Positions.continueLimit) { episodes[index].backdrop = await titles.learn(episodes[index].title)?.backdrop }
            try Task.checkCancellation()
            guard isSignedIn else { throw CancellationError() }
            if app.merge(UpNextList(episodes: episodes, read: now)) { home.tv.sendUpNext() }
            // Asked again at the next sync when The Movie Database did not answer.
            state.upNextFor = isComplete ? state.changes : nil
            let again = episodes.filter { next in
                titles.catalogue.cards.contains { $0.summary?.id == next.title && $0.record(season: next.season, episode: next.episode, app.positions)?.watched == true }
            }
            log("Trakt: Up Next has \(episodes.count) shows, \(missing.count) not in the library, \(again.count) with a next episode watched before, \(changed) carrying on after an earlier episode, \(added) added, \(coming.count) not out yet")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            log("Trakt: Up Next could not be read, \((error as? TraktFailure).map { "\($0)" } ?? "error")")
        }
    }

    /// The next episodes of shows that have been watched as far as they are out. Only those that can fit on the shelf are looked up.
    private func upcoming(
        _ client: TraktClient, _ state: inout TraktState, _ token: String, besides episodes: [UpNextEpisode], dropped: [Int: Double], now: Double
    ) async throws -> [UpNextEpisode] {
        let titles = home.titles
        let times = episodes.map(\.time).sorted(by: >)
        let oldest = times.count >= Positions.continueLimit ? times[Positions.continueLimit - 1] : 0
        var (all, releases): ([UpNextEpisode], [String: TraktState.KnownRelease]) = ([], [:])
        for show in state.caughtUp(besides: Set(episodes.map(\.show)), dropped: dropped).prefix(Self.upcomingLookups) where show.play.time >= oldest {
            guard all.count < Positions.continueLimit else { break }
            let id = TitleID(.show, show.show)
            // Most shows are over, or their next episode is not listed yet.
            guard case .known(let after?) = await EpisodeLookup.nextResult(id, show.play.place, using: titles), let name = await titles.learn(id)?.name else { continue }
            let day = await titles.episodeList(id, season: after.season)?.first { $0.number == after.episode }?.aired
            // Long out, so Trakt counts the episodes of this show in another way.
            if let day, day < String(TraktClient.text(now - Self.releaseSlack).prefix(10)) { continue }
            let key = TraktItem(title: id, place: after).key
            var known = state.releases?[key]
            if known.map({ now - $0.read > Self.releaseLife }) ?? true {
                do {
                    known = .init(time: try await client.release(show.show, after, token), read: now)
                } catch {
                    try Task.checkCancellation()
                    log("Trakt: a release date could not be read, \((error as? TraktFailure).map { "\($0)" } ?? "error")")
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
    private func dropped(_ client: TraktClient, _ token: String) async throws -> [Int: Double] {
        do {
            return try await client.dropped(token)
        } catch {
            try Task.checkCancellation()
            log("Trakt: dropped shows could not be read, \((error as? TraktFailure).map { "\($0)" } ?? "error")")
            return [:]
        }
    }

    private func remember(_ new: TraktState) {
        guard new != state else { return }
        state = new
        stateFile.save(new)
    }

    private func access(_ client: TraktClient, renew: Bool = false) async throws -> String {
        guard let old = tokens else { throw TraktFailure.signedOut }
        if !renew, old.expires.timeIntervalSinceNow > Self.renewBefore { return old.access }
        // A renewal must be kept even when the sync around it is cancelled, because the old token works only once.
        let new = try await Task { try await client.renewed(old) }.value
        guard tokens == old else { throw CancellationError() }
        keep(new)
        return new.access
    }

    // MARK: Playing now

    func opened(_ session: PlayerSession) {
        self.session = session
        watch()
    }

    func closed(_ session: PlayerSession) {
        if self.session === session { self.session = nil }
        sync(after: 1)
    }

    /// Follows what plays here or on the TV, for as long as something does.
    func watch() {
        guard isSignedIn, watching == nil else { return }
        watching = Task {
            while isSignedIn, session != nil || home.tv.isPlaying || live.shown != nil {
                let wait = await tellWhatPlays() ? Self.lookEvery : Self.lookAgainAfter
                try? await Task.sleep(for: .seconds(wait))
            }
            watching = nil
        }
    }

    private func tellWhatPlays() async -> Bool {
        // One thing at a time, because Trakt allows one change each second. A TV that is loading will play again in a moment.
        let tv = home.tv
        guard syncing == nil, tv.state?.status != "loading", tv.state?.status != "buffering" else { return true }
        if tv.isPlaying, tv.paired?.trakt == true, session?.isPlaying != true {
            live.handedOver()
            return true
        }
        guard let step = live.look(playingNow, at: .now) else { return true }
        do {
            try await client.show(step, try await access(client))
            live.told(step, at: .now)
            var new = state
            new.told(step, at: .now)
            remember(new)
            couldShow = true
            return true
        } catch {
            guard couldShow else { return false }
            couldShow = false
            log("Trakt: could not show what plays, \((error as? TraktFailure).map { "\($0)" } ?? "error")")
            return false
        }
    }

    private var playingNow: TraktLive.Look? {
        let tv = home.tv
        var now: (file: FileID, position: Double, duration: Double)?
        if let session, session.isPlaying {
            now = (session.video.id, session.position, session.duration)
        } else if tv.isOwnVideo, let state = tv.state, state.status == "playing", let file = state.file.flatMap({ FileID($0) }) {
            now = (file, tv.livePosition, state.duration)
        }
        guard let now, now.duration > 0, let item = TraktMerge.item(for: now.file, in: home.titles.catalogue) else { return nil }
        return .init(item: item, position: now.position, duration: now.duration)
    }

    // MARK: Sending

    private nonisolated static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        return URLSession(configuration: settings)
    }()

    private nonisolated static func sender(_ clientID: String) -> @Sendable (TraktRequest, String?) async throws -> TraktReply {
        { request, token in
            var address = URL(string: request.isSignIn ? "https://auth.trakt.tv" : "https://api.trakt.tv")!.appending(path: request.path)
            if !request.query.isEmpty { address.append(queryItems: request.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) }
            var call = URLRequest(url: address)
            call.httpMethod = request.method
            call.httpBody = request.body
            call.setValue("application/json", forHTTPHeaderField: "Content-Type")
            call.setValue("2", forHTTPHeaderField: "trakt-api-version")
            call.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
            if let token { call.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            do {
                let (data, response) = try await session.data(for: call)
                let http = response as? HTTPURLResponse
                return TraktReply(status: http?.statusCode ?? 0, data: data, retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
            } catch {
                try Task.checkCancellation()
                throw TraktFailure.noAnswer
            }
        }
    }

    private func log(_ text: String) { EventLog.shared.add(text) }
}
