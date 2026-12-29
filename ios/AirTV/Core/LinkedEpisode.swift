import Foundation

/// An episode as The Movie Database lists it, with only what is needed to recognise a file.
struct ListedEpisode: Codable, Equatable, Sendable {
    var season: Int
    var number: Int
    var name: String
    /// Such as 2020-03-01.
    var aired: String?
}

/// Finds the episode in a file that was linked to a show by hand. Its name was too odd to be found by itself, so more is tried here.
enum LinkedEpisode {
    /// The season is nil when nothing names it. Without episodes, the file's place follows from the others on its card.
    static func place(_ video: Video, of show: TitleSummary, number: Int?, listed: [ListedEpisode]) -> (season: Int?, episodes: [Int]) {
        let text = Title.spaced((video.fileName as NSString).deletingPathExtension)
        let own = Guess.season(text)
        let season = own ?? video.path.reversed().lazy.compactMap(Guess.season).first
        func isListed(_ number: Int) -> Bool { listed.isEmpty || listed.contains { $0.season == season ?? 1 && $0.number == number } }

        if let episode = Guess.episodeWord(text), season != nil || isListed(episode) { return (season ?? 1, [episode]) }
        if let found = named(text, show, listed.filter { season == nil || $0.season == season }) { return (found.season, [found.number]) }
        // "Season 2" in the file's own name is not episode 2.
        if own == nil, let number, isListed(number) { return (season ?? 1, [number]) }
        return (season, [])
    }

    /// The one episode that was first shown on the date in the text, or whose name is in it.
    private static func named(_ text: String, _ show: TitleSummary, _ listed: [ListedEpisode]) -> ListedEpisode? {
        if let date = Title.fullDate(in: text) {
            let shown = listed.filter { $0.aired == date }
            if shown.count == 1 { return shown[0] }
        }
        var words = Guess.plain(Title.bare(Title.undated(text).text)).split(separator: " ")
        // A first episode can have the name of the show, which is in every file.
        let names = [show.name, show.originalName].map { Guess.plain($0).split(separator: " ") }
        if let name = names.filter({ words.starts(with: $0) }).max(by: { $0.count < $1.count }) { words.removeFirst(name.count) }
        let spoken = words.filter { !$0.allSatisfy(\.isNumber) }.count

        let found = listed.compactMap { episode -> (length: Int, episode: ListedEpisode)? in
            let name = Guess.plain(episode.name).split(separator: " ")
            // "Episode 3" is no name. A short name inside a long one is chance.
            guard !name.isEmpty, !(name.count == 2 && name[0] == "episode" && Int(name[1]) != nil) else { return nil }
            guard name.count > 1 ? name.count * 2 >= spoken : spoken <= 1, words.count >= name.count else { return nil }
            guard let start = (0...(words.count - name.count)).first(where: { words[$0..<($0 + name.count)].elementsEqual(name) }) else { return nil }
            // "Low Tide 2" is not "Low Tide", but a year can follow.
            if start + name.count < words.count, let after = Int(words[start + name.count]), !(1900...2100).contains(after) { return nil }
            return (name.count, episode)
        }
        let longest = found.map(\.length).max()
        let best = found.filter { $0.length == longest }
        return best.count == 1 ? best[0].episode : nil
    }
}
