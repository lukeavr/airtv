import Foundation

/// What the list of addon streams shows. It stays that way for every title, until it is changed.
struct StreamFilter: Codable, Equatable, Sendable {
    var service: DebridService?
    /// The addon's address.
    var addon: String?

    var count: Int { (service == nil ? 0 : 1) + (addon == nil ? 0 : 1) }
}

/// What the addons offer for one title or episode. Each addon's answer is added when it comes. The TV has the same rules in library.ts.
struct StreamList: Equatable, Sendable {
    struct Answer: Equatable, Sendable {
        /// The addon's address, which is never shown or logged.
        var address: String
        var name: String
        var isDone = false
        var streams: [StremioStream] = []
        var problems: [String] = []
    }

    struct Row: Identifiable, Equatable, Sendable {
        var address: String
        /// The addon's name, with a number when there are two of the same.
        var addon: String
        var stream: StremioStream

        var id: String { "\(address)|\(stream.id)" }
    }

    private(set) var answers: [Answer] = []

    init(_ addons: [(address: String, name: String)] = []) {
        var seen: [String: Int] = [:]
        for (address, name) in addons {
            let name = name.isEmpty ? URL(string: address)?.host ?? "Stremio addon" : name
            seen[name, default: 0] += 1
            // Two of the same addon, each with a service of its own, are told apart.
            answers.append(Answer(address: address, name: seen[name]! > 1 ? "\(name) \(seen[name]!)" : name))
        }
    }

    mutating func take(_ address: String, _ streams: [StremioStream], _ problems: [String]) {
        guard let index = answers.firstIndex(where: { $0.address == address }) else { return }
        (answers[index].isDone, answers[index].streams, answers[index].problems) = (true, streams, problems)
    }

    /// The filter as it can be used here: an addon that has been removed since no longer counts.
    func usable(_ filter: StreamFilter) -> StreamFilter {
        StreamFilter(service: filter.service, addon: answers.contains { $0.address == filter.addon } ? filter.addon : nil)
    }

    private func asked(_ filter: StreamFilter) -> [Answer] {
        let addon = usable(filter).addon
        return answers.filter { addon == nil || $0.address == addon }
    }

    /// The streams of every addon that has answered, the best first.
    func rows(_ filter: StreamFilter) -> [Row] {
        var seen: Set<String> = []
        let all = asked(filter).flatMap { answer in answer.streams.map { Row(address: answer.address, addon: answer.name, stream: $0) } }
            .filter { (filter.service == nil || $0.stream.service == filter.service) && seen.insert($0.id).inserted }
        // Streams that are equally good stay in the order of the addons.
        return all.enumerated().sorted { first, second in
            if StremioRule.isBetter(first.element.stream, second.element.stream) { return true }
            return !StremioRule.isBetter(second.element.stream, first.element.stream) && first.offset < second.offset
        }.map(\.element)
    }

    /// The services that the addons have offered so far, and the chosen one.
    func services(_ filter: StreamFilter) -> [DebridService] {
        DebridService.allCases.filter { service in service == filter.service || answers.contains { $0.streams.contains { $0.service == service } } }
    }

    func problems(_ filter: StreamFilter) -> [String] { asked(filter).flatMap(\.problems) }

    /// Such as "Waiting for Comet…". Nil once every addon has answered.
    func waiting(_ filter: StreamFilter) -> String? {
        let names = asked(filter).filter { !$0.isDone }.map(\.name)
        return names.isEmpty ? nil : "Waiting for \(names.count > 2 ? "\(names.count) addons" : names.joined(separator: " and "))…"
    }

    /// What to say when there is nothing to show and nothing to wait for.
    func nothing(_ filter: StreamFilter) -> String? {
        guard rows(filter).isEmpty, waiting(filter) == nil, problems(filter).isEmpty else { return nil }
        return usable(filter).count > 0 ? "Nothing matches these filters." : "The addons have nothing for this title."
    }

    /// The stream to take at once for the next episode of a video that came from this addon.
    func next(from provider: String, _ filter: StreamFilter) -> StremioStream? {
        rows(filter).first { $0.stream.addon == provider && !$0.stream.waits }?.stream
    }
}
