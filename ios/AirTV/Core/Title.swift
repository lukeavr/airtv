import Foundation

/// Makes a readable title from a file or folder name.
///
/// A library can hold thousands of files, so this uses `NSRegularExpression`, which is many times faster than Swift's own `Regex`.
enum Title {
    static func tidy(file name: String) -> String { tidy((name as NSString).deletingPathExtension, original: name) }
    static func tidy(folder name: String) -> String { tidy(name, original: name) }

    private static func tidy(_ name: String, original: String) -> String {
        // A dot stays only between two single digits, as in 5.1.
        let text = replace(group, in: replace(dot, in: name.replacingOccurrences(of: "_", with: " "), with: " "), with: "") as NSString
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

    private static func pattern(_ text: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: text) } catch { fatalError("Bad pattern: \(text)") }
    }

    private static func first(_ pattern: NSRegularExpression, in text: NSString, from start: Int) -> NSTextCheckingResult? {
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
