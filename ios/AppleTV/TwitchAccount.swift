import Foundation
import Observation

/// What a profile chose for Twitch on this Apple TV, and its sign-in, which is only used to read which followed channels are live.
/// On an LG TV, `tv/service/src/twitchaccount.ts` does this. The sign-in is in the Keychain. It is never logged and never leaves the TV.
@MainActor
@Observable
final class TwitchAccount {
    /// What the Twitch button opens.
    enum Opens: String { case live, app }

    private struct Account: Codable {
        var clientID: String
        var access: String
        var refresh: String
        var id: String
        var name: String
    }

    var opens: Opens { didSet { UserDefaults.standard.set(opens.rawValue, forKey: opensKey) } }
    private var account: Account? {
        didSet { Keychain.set(account.flatMap { try? JSONEncoder().encode($0) }, for: secret) }
    }
    /// The name of the account that is signed in.
    var name: String? { account?.name }

    /// The followed channels that are live. Nil until Twitch has answered.
    private(set) var live: [TwitchLive]?
    private(set) var problem: String?
    /// The code to enter on a phone.
    private(set) var code: String?
    private(set) var isSigningIn = false

    @ObservationIgnored private let opensKey: String
    @ObservationIgnored private let secret: String
    @ObservationIgnored private var signingIn: Task<Void, Never>?
    @ObservationIgnored private var renewing: Task<Void, Error>?

    private struct SignedOut: Error {}

    init(_ home: Home) {
        opensKey = home.choice("twitchOpens")
        secret = home.secret("twitch")
        opens = UserDefaults.standard.string(forKey: opensKey).flatMap(Opens.init) ?? .live
        account = Keychain.data(secret).flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }

    // MARK: Signing in

    /// Asks for a code, and waits until it has been entered.
    func signIn(clientID: String) {
        cancelSignIn()
        isSigningIn = true
        problem = nil
        signingIn = Task {
            do {
                try await ask(clientID)
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? TwitchFailure)?.signInText ?? "Twitch did not answer. Try again."
            }
            guard !Task.isCancelled else { return }
            (code, isSigningIn) = (nil, false)
        }
    }

    func cancelSignIn() {
        signingIn?.cancel()
        (signingIn, code, isSigningIn) = (nil, nil, false)
    }

    private func ask(_ clientID: String) async throws {
        let answer = try await post("device", ["client_id": clientID, "scopes": TwitchRule.scope])
        let asked = try TwitchRule.device(status: answer.status, answer.data)
        try Task.checkCancellation()
        code = asked.code
        while true {
            try await Task.sleep(for: .seconds(asked.wait))
            // One question that gets no answer is not the end of it.
            guard let reply = try? await post("token", [
                "client_id": clientID, "scopes": TwitchRule.scope, "device_code": asked.device, "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ]) else {
                try Task.checkCancellation()
                continue
            }
            try Task.checkCancellation()
            guard let tokens = try TwitchRule.tokens(status: reply.status, reply.data) else { continue }
            var request = URLRequest(url: URL(string: "https://id.twitch.tv/oauth2/validate")!)
            request.setValue("OAuth \(tokens.access)", forHTTPHeaderField: "Authorization")
            let who = try await send(request)
            guard let person = TwitchRule.person(status: who.status, who.data) else { throw TwitchFailure.noAnswer }
            try Task.checkCancellation()
            account = Account(clientID: clientID, access: tokens.access, refresh: tokens.refresh, id: person.id, name: person.name)
            live = nil
            log("signed in")
            return
        }
    }

    func signOut() {
        cancelSignIn()
        guard let old = account else { return }
        account = nil
        live = nil
        problem = nil
        Task { _ = try? await post("revoke", ["client_id": old.clientID, "token": old.access]) }
    }

    // MARK: Live channels

    /// Asks which followed channels are live.
    func refresh() async {
        guard account != nil else { return }
        do {
            for _ in 0..<2 {
                guard let now = account else { throw SignedOut() }
                var request = URLRequest(url: URL(string: "https://api.twitch.tv/helix/streams/followed?first=100&user_id=\(now.id)")!)
                request.setValue("Bearer \(now.access)", forHTTPHeaderField: "Authorization")
                request.setValue(now.clientID, forHTTPHeaderField: "Client-Id")
                let answer = try await send(request)
                if answer.status == 200 {
                    // The pictures are kept on this Apple TV, so each five minutes have an address of their own.
                    live = TwitchLive.read(answer.data, stamp: Int(Date.now.timeIntervalSince1970 / 300))
                    problem = nil
                    return
                }
                guard answer.status == 401 else { throw TwitchFailure.noAnswer }
                if account?.access == now.access { try await renew() }
            }
            throw TwitchFailure.noAnswer
        } catch {
            guard !Task.isCancelled else { return }
            problem = account == nil ? nil : "Twitch did not answer. Go back and open this page again."
        }
    }

    /// Each renewal can be used once, so two questions at the same time share it. It carries on when the page that asked has closed.
    private func renew() async throws {
        if let renewing { return try await renewing.value }
        let work = Task {
            defer { renewing = nil }
            guard let old = account else { return }
            let answer = try await post("token", ["client_id": old.clientID, "grant_type": "refresh_token", "refresh_token": old.refresh])
            guard account?.refresh == old.refresh else { return }
            if answer.status == 400 || answer.status == 401 {
                account = nil
                live = nil
                return log("signed out")
            }
            guard let tokens = try TwitchRule.tokens(status: answer.status, answer.data) else { throw TwitchFailure.noAnswer }
            account?.access = tokens.access
            account?.refresh = tokens.refresh
        }
        renewing = work
        try await work.value
    }

    // MARK: Asking Twitch

    private func post(_ path: String, _ fields: [String: String]) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: URL(string: "https://id.twitch.tv/oauth2/\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = TwitchRule.form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        var request = request
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func log(_ text: String) { EventLog.shared.add("Twitch: \(text)") }
}
