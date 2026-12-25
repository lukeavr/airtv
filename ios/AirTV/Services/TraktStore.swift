import SwiftUI

/// The Trakt account: signing in, and keeping its history and AirTV's in step.
@MainActor
@Observable
final class TraktStore {
    static let shared = TraktStore()

    private(set) var clientID = Keychain.text("traktClient") ?? ""
    private(set) var name = UserDefaults.standard.string(forKey: "traktName") ?? ""
    /// The code to enter on Trakt's site while signing in.
    private(set) var code: TraktCode?
    private(set) var isSyncing = false
    private(set) var synced: Date?
    private(set) var problem: String?
    private var tokens = Keychain.data("trakt").flatMap { try? JSONDecoder().decode(TraktTokens.self, from: $0) }

    /// The video open on this device. Trakt hears about it when it is closed.
    @ObservationIgnored var playing: FileID?

    @ObservationIgnored private var state = SavedFile<TraktState>("trakt").load() ?? TraktState()
    @ObservationIgnored private var planned: (task: Task<Void, Never>, time: Date)?
    @ObservationIgnored private var wantsMore = false
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var signing: Task<Void, Error>?

    /// All plays are read again after a week, which finds what was removed or added with an old date.
    private static let readAllAfter: TimeInterval = 7 * 24 * 60 * 60
    private static let returnAfter: TimeInterval = 5 * 60
    private static let renewBefore: TimeInterval = 60 * 60

    var isSignedIn: Bool { tokens != nil }

    private init() {}

    private var client: TraktClient { TraktClient(clientID: clientID, send: Self.sender(clientID)) }

    // MARK: Signing in

    /// Shows a code, then waits until it has been entered on Trakt's site.
    func signIn(_ text: String) async throws {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelSignIn()
        let client = TraktClient(clientID: id, send: Self.sender(id))
        let task = Task {
            defer { if !Task.isCancelled { code = nil } }
            let new = try await client.code()
            try Task.checkCancellation()
            code = new
            guard let tokens = try await client.tokens(for: new) else { throw SignInFailure() }
            try Task.checkCancellation()
            clientID = id
            Keychain.set(id, for: "traktClient")
            keep(tokens)
            let user = (try? await client.userName(tokens.access)) ?? ""
            // The same account carries on with what it was told before.
            if user.isEmpty || user != name { state = TraktState() }
            (name, problem) = (user, nil)
            UserDefaults.standard.set(user, forKey: "traktName")
            log("Trakt: signed in")
            sync(after: 0)
        }
        signing = task
        try await task.value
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
        (name, synced, state) = ("", nil, TraktState())
        UserDefaults.standard.removeObject(forKey: "traktName")
        SavedFile<TraktState>("trakt").delete()
    }

    func clear() {
        cancelSignIn()
        if isSignedIn { signOut() } else { forgetAccount() }
        clientID = ""
        problem = nil
        Keychain.set(nil as String?, for: "traktClient")
    }

    private func keep(_ new: TraktTokens?) {
        tokens = new
        Keychain.set(new.flatMap { try? JSONEncoder().encode($0) }, for: "trakt")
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
        syncing = Task {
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
            }
        }
    }

    private func run() async {
        // Until every title has been looked up, some files cannot be told apart from unknown ones.
        guard isSignedIn, TitleStore.shared.isReady, TitleStore.shared.waiting == 0 else { return }
        do {
            try await exchange()
            (synced, problem) = (.now, nil)
        } catch is CancellationError {
            return
        } catch TraktFailure.signedOut {
            guard !Task.isCancelled else { return }
            log("Trakt: signed out by Trakt")
            keep(nil)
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

        let catalogue = TitleStore.shared.catalogue
        let merge = await Task.detached(priority: .utility) { TraktMerge(catalogue) }.value
        let records = merge.fromTrakt(new, AppModel.shared.positions)
        if AppModel.shared.merge(records) { TVModel.shared.sendAllPositions() }

        let busy = [playing?.description, TVModel.shared.isPlaying ? TVModel.shared.state?.file : nil].compactMap(\.self)
        let news = merge.toTrakt(new, AppModel.shared.positions, playing: Set(busy))
        defer { if isSignedIn { remember(new) } }
        try await client.tell(news, &new, token)
        if !records.isEmpty || !news.isEmpty {
            log("Trakt: \(records.count) records taken in. Sent \(news.plays.count) plays and \(news.progress.count) places, removed \(news.removed.count) places")
        }
    }

    private func remember(_ new: TraktState) {
        guard new != state else { return }
        state = new
        SavedFile<TraktState>("trakt").save(new)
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
