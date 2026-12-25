import Foundation

/// Makes a readable title from a file or folder name.
enum Title {
    static func tidy(file name: String) -> String { tidy((name as NSString).deletingPathExtension, original: name) }
    static func tidy(folder name: String) -> String { tidy(name, original: name) }

    private static func tidy(_ name: String, original: String) -> String {
        var text = name.replacingOccurrences(of: "_", with: " ")
        // A dot stays only between two single digits, as in 5.1.
        text = text.replacing(#/(?<before>.?.?)\.(?<after>\d?\d?)/#) { match in
            let (before, after) = (Array(match.before), Array(match.after))
            let single = before.last?.isNumber == true && (before.count < 2 || !before[0].isNumber) && after.count == 1
            return "\(match.before)\(single ? "." : " ")\(match.after)"
        }
        text = text.replacing(#/^\s*\[[^\]]*\]/#, with: "")

        var result: String
        if let match = text.firstMatch(of: episode) {
            let show = clean(text[..<match.range.lowerBound])
            let number = match.season.flatMap { Int($0) } ?? match.otherSeason.flatMap { Int($0) } ?? 0
            let first = match.episode.flatMap { Int($0) } ?? match.otherEpisode.flatMap { Int($0) } ?? 0
            let last = match.last.flatMap { Int($0) }.map { "-\($0)" } ?? ""
            let name = clean(beforeTechnicalWords(text[match.range.upperBound...]))
            result = [show, "S\(number) E\(first)\(last)", name].filter { !$0.isEmpty }.joined(separator: ", ")
        } else {
            let start = beforeTechnicalWords(text[...])
            result = clean(start)
            if let year = lastYear(in: start) {
                let before = clean(start[..<year.lowerBound])
                if !before.isEmpty { result = "\(before) (\(start[year]))" }
            }
        }
        return result.isEmpty ? original : result
    }

    nonisolated(unsafe) private static let episode =
        #/\b(?:[Ss](?<season>\d{1,2}) ?[Ee](?<episode>\d{1,3})(?:-?[Ee](?<last>\d{1,3}))?|(?<otherSeason>\d{1,2})[xX](?<otherEpisode>\d{2,3}))\b/#

    // WEB, DV and PROPER count only in capitals, because they are also ordinary words.
    nonisolated(unsafe) private static let technical = #/
        \b(?: (?i: 480p | 720p | 1080[pi] | 2160p | 4k | uhd | blu-?ray | bdrip | brrip | web-?rip | web[\ \-]dl | hdtv | dvdrip | remux
        | hdr | hdr10\+? | [xh]\ ?26[45] | hevc | avc | av1 | aac | e?ac-?3 | ddp | dts | truehd | atmos | 10-?bit | repack )
        | WEB | DV | PROPER | DDP?\d | AAC\d )(?!\w)
        /#

    private static func beforeTechnicalWords(_ text: Substring) -> Substring {
        text.firstMatch(of: technical).map { text[..<$0.range.lowerBound] } ?? text
    }

    /// The last year that comes after the first word.
    private static func lastYear(in text: Substring) -> Range<Substring.Index>? {
        let next = Calendar(identifier: .gregorian).component(.year, from: .now) + 1
        return text.matches(of: #/\b(?:19|20)\d{2}\b/#).last { match in
            Int(match.output).map { $0 <= next } == true && !clean(text[..<match.range.lowerBound]).isEmpty
        }?.range
    }

    private static func clean(_ text: Substring) -> String {
        text.replacing(#/[\(\[\{]\s*[\)\]\}]/#, with: " ")
            .replacing(#/\s+/#, with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–.,([{"))
    }
}
