import Foundation

/// A streaming service or broadcaster to look around in. The TV has the same list in shared/providers.ts.
/// Shows go by who first showed them. The Movie Database does not keep that for movies, so they go by where they stream now,
/// or by the provider's own film company.
struct Provider: Hashable, Sendable, Identifiable {
    enum Movies: Hashable, Sendable {
        /// The number of the service in the list of where to watch, which comes from JustWatch.
        case streaming(String)
        /// Numbers of film companies.
        case madeBy(String)
    }

    var id: String
    var name: String
    /// The Movie Database's numbers for the channels. A line between numbers means any of them.
    var networks: String
    /// Nil when there is no useful list of movies.
    var movies: Movies?

    /// The country whose streaming lists are used.
    static let country = "ZA"

    static let all: [Provider] = [
        .init(id: "netflix", name: "Netflix", networks: "213", movies: .streaming("8")),
        .init(id: "prime", name: "Prime Video", networks: "1024", movies: .streaming("119|9")),
        .init(id: "apple", name: "Apple TV", networks: "2552", movies: .streaming("350")),
        .init(id: "disney", name: "Disney+", networks: "2739", movies: .streaming("337")),
        .init(id: "bbc", name: "BBC", networks: "4|332|3|100|1155", movies: .madeBy("288")),
        .init(id: "showmax", name: "Showmax", networks: "2265"),
        .init(id: "mnet", name: "M-Net", networks: "192"),
        .init(id: "hbo", name: "HBO", networks: "49|3186", movies: .madeBy("3268|7429")),
        .init(id: "channel4", name: "Channel 4", networks: "26", movies: .madeBy("6705")),
        .init(id: "itv", name: "ITV", networks: "9|5871"),
        .init(id: "paramount", name: "Paramount+", networks: "4330"),
        .init(id: "hulu", name: "Hulu", networks: "453"),
        .init(id: "peacock", name: "Peacock", networks: "3353"),
        .init(id: "crunchyroll", name: "Crunchyroll", networks: "1112", movies: .streaming("283")),
    ]

    static func named(_ id: String) -> Provider? { all.first { $0.id == id } }

    func has(_ kind: Guess.Kind) -> Bool { kind == .show || movies != nil }

    /// What to ask The Movie Database for.
    func items(_ kind: Guess.Kind) -> [String: String] {
        if kind == .show { return ["with_networks": networks] }
        switch movies {
        case .streaming(let service): return ["with_watch_providers": service, "watch_region": Self.country, "with_watch_monetization_types": "flatrate"]
        case .madeBy(let companies): return ["with_companies": companies]
        case nil: return [:]
        }
    }

    /// What the list holds, in one line. JustWatch has to be named wherever its data is used.
    func note(_ kind: Guess.Kind) -> String {
        if kind == .show { return "Shows first released by \(name)" }
        if case .streaming = movies { return "Movies on \(name) in South Africa, from JustWatch" }
        return "Movies made with \(name)"
    }
}
