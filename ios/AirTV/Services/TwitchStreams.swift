import Foundation

/// Asks Twitch where a live channel can be played. Nothing about the person goes with it, because AirTV asks without a sign-in.
enum TwitchStreams {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.httpAdditionalHeaders = [
            "Client-ID": TwitchRule.client,
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        ]
        return URLSession(configuration: settings)
    }()

    /// The qualities of a channel, best first. Their links work for a limited time, so every start asks for new ones.
    static func qualities(of channel: TwitchChannel) async throws -> [TwitchQuality] {
        var request = URLRequest(url: URL(string: "https://gql.twitch.tv/gql")!)
        request.httpMethod = "POST"
        request.httpBody = TwitchRule.passRequest(channel)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let answer = try await ask(request)
        let pass = try TwitchRule.pass(status: answer.status, answer.data)
        guard let address = TwitchRule.list(channel, pass, number: Int.random(in: 0..<1_000_000)) else { throw TwitchFailure.refused("bad address") }
        let list = try await ask(URLRequest(url: address))
        return try TwitchRule.qualities(status: list.status, list.data)
    }

    private static func ask(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        do {
            let (data, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            try Task.checkCancellation()
            throw TwitchFailure.noAnswer
        }
    }
}
