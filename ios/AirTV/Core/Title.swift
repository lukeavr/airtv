import Foundation

/// Makes a readable title from a file or folder name.
///
/// A library can hold thousands of files, so this uses `NSRegularExpression`, which is many times faster than Swift's own `Regex`.
enum Title {
    static func tidy(file name: String) -> String { tidy((name as NSString).deletingPathExtension, original: name) }
    static func tidy(folder name: String) -> String { tidy(name, original: name) }

    private static func tidy(_ name: String, original: String) -> String {
        let text = spaced(name) as NSString
        let result: String
        if let match = first(episode, in: text, from: 0) {
            let number = { (group: Int) -> Int? in
                let range = match.range(at: group)
                return range.location == NSNotFound ? nil : Int(text.substring(with: range))
            }
            let show = clean(text.substring(to: match.range.location))
            let last = number(3).map { "-\($0)" } ?? ""
            let name = clean(beforeTechnicalWords(text.substring(from: NSMaxRange(match.range)) as NSString))
            let place = "S\(number(1) ?? number(4) ?? 0) E\(number(2) ?? number(5) ?? 0)\(last)"
            result = [show, place, name].filter { !$0.isEmpty }.joined(separator: ", ")
        } else {
            let start = beforeTechnicalWords(text) as NSString
            result = withYear(start) ?? clean(start as String)
        }
        return result.isEmpty ? original : result
    }

    /// What a file name says about its quality, such as "4K, HDR, Remux".
    static func quality(of name: String) -> String {
        let text = spaced(name) as NSString
        return qualities.compactMap { first($0.pattern, in: text) == nil ? nil : $0.name }.joined(separator: ", ")
    }

    private static let qualities = [
        (#"(?i)\b(?:2160p|4k|uhd)\b"#, "4K"), (#"(?i)\b1080[pi]\b"#, "1080p"), (#"(?i)\b720p\b"#, "720p"), (#"(?i)\b(?:480p|576p|dvdrip)\b"#, "SD"),
        (#"(?i)\b(?:dolby ?vision|dovi)\b|\bDV\b"#, "Dolby Vision"), (#"(?i)\bhdr(?:10)?\b"#, "HDR"), (#"(?i)\bremux\b"#, "Remux"),
        (#"(?i)\batmos\b"#, "Atmos"),
    ].map { (pattern: pattern($0.0), name: $0.1) }

    // MARK: Parts, for looking a title up

    /// The name with spaces for dots, and without a group at the start. A dot stays only between two single digits, as in 5.1.
    static func spaced(_ name: String) -> String {
        replace(group, in: replace(dot, in: name.replacingOccurrences(of: "_", with: " "), with: " "), with: "")
    }

    /// The show, season and episodes in names such as "Sea Life S01E02".
    static func episode(in text: String) -> (show: String, season: Int, episodes: [Int])? {
        let text = text as NSString
        guard let match = first(episode, in: text), let season = number(1, match, text) ?? number(4, match, text),
              let start = number(2, match, text) ?? number(5, match, text) else { return nil }
        let end = number(3, match, text) ?? start
        return (text.substring(to: match.range.location), season, end > start && end - start < 30 ? Array(start...end) : [start])
    }

    /// The name and year before the first technical word.
    static func split(_ text: String) -> (name: String, year: Int?) {
        let start = beforeTechnicalWords(text as NSString) as NSString
        for match in year.matches(in: start as String, range: NSRange(location: 0, length: start.length)).reversed() {
            let before = clean(start.substring(to: match.range.location))
            if !before.isEmpty, let number = Int(start.substring(with: match.range)), number <= latestYear { return (before, number) }
        }
        return (clean(start as String), nil)
    }

    static func number(_ group: Int, _ match: NSTextCheckingResult, _ text: NSString) -> Int? {
        let range = match.range(at: group)
        return range.location == NSNotFound ? nil : Int(text.substring(with: range))
    }

    private static let dot = pattern(#"(?<!(?<!\d)\d)\.|\.(?!\d(?!\d))"#)
    private static let group = pattern(#"^\s*\[[^\]]*\]"#)
    private static let episode = pattern(#"\b(?:[Ss](\d{1,2}) ?[Ee](\d{1,3})(?:-?[Ee](\d{1,3}))?|(\d{1,2})[xX](\d{2,3}))\b"#)
    private static let year = pattern(#"\b(?:19|20)\d{2}\b"#)
    private static let emptyBrackets = pattern(#"[(\[{]\s*[)\]}]"#)
    private static let spaces = pattern(#"\s+"#)

    // WEB, DV and PROPER count only in capitals, because they are also ordinary words.
    private static let technical = pattern(
        #"\b(?:(?i:480p|720p|1080[pi]|2160p|4k|uhd|blu-?ray|bdrip|brrip|web-?rip|web[ -]dl|hdtv|dvdrip|remux|hdr|hdr10\+?"#
            + #"|[xh] ?26[45]|hevc|avc|av1|aac|e?ac-?3|ddp|dts|truehd|atmos|10-?bit|repack)|WEB|DV|PROPER|DDP?\d|AAC\d)(?!\w)"#
    )

    private static let latestYear = Calendar(identifier: .gregorian).component(.year, from: .now) + 1

    static func pattern(_ text: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: text) } catch { fatalError("Bad pattern: \(text)") }
    }

    static func first(_ pattern: NSRegularExpression, in text: NSString, from start: Int = 0) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text as String, range: NSRange(location: start, length: text.length - start))
    }

    private static func replace(_ pattern: NSRegularExpression, in text: String, with new: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.utf16.count), withTemplate: new)
    }

    private static func beforeTechnicalWords(_ text: NSString) -> String {
        first(technical, in: text, from: 0).map { text.substring(to: $0.range.location) } ?? text as String
    }

    /// The text before the last year that comes after the first word, then that year in brackets.
    private static func withYear(_ text: NSString) -> String? {
        for match in year.matches(in: text as String, range: NSRange(location: 0, length: text.length)).reversed() {
            let found = text.substring(with: match.range)
            let before = clean(text.substring(to: match.range.location))
            if !before.isEmpty, let number = Int(found), number <= latestYear { return "\(before) (\(found))" }
        }
        return nil
    }

    private static let edges = CharacterSet(charactersIn: " -–.,([{")

    private static func clean(_ text: String) -> String {
        replace(spaces, in: replace(emptyBrackets, in: text, with: " "), with: " ").trimmingCharacters(in: edges)
    }
}
