import Foundation

/// iOS 13 brought this protocol. Nothing here needs Apple's own.
protocol Identifiable {
    associatedtype ID: Hashable
    var id: ID { get }
}

/// Work that is no longer wanted.
struct CancellationError: Error {}

/// What later versions of iOS do by themselves, for the code that the main app shares.
enum Old {
    static func sleep(_ seconds: Int) { Thread.sleep(forTimeInterval: Double(seconds)) }
    static func sleep(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private static func style(_ parts: Bool) -> ISO8601DateFormatter {
        let style = ISO8601DateFormatter()
        style.formatOptions = parts ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return style
    }

    /// Making one takes long, and a library has thousands of dates. They can be used from any thread.
    private static let (whole, exact) = (style(false), style(true))

    static func date(_ text: String) -> Date? { whole.date(from: text) ?? exact.date(from: text) }
    /// Such as 2026-12-29T12:00:00Z.
    static func text(_ date: Date, parts: Bool = false) -> String { (parts ? exact : whole).string(from: date) }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// The two letters of a language that is given with three, such as `en` for `eng`.
    static func shortLanguage(_ code: String) -> String {
        guard code.count == 3 else { return code }
        return languages[code] ?? code
    }

    /// The codes that video files use. Some languages have two of three letters.
    private static let languages = [
        "afr": "af", "alb": "sq", "sqi": "sq", "ara": "ar", "arm": "hy", "hye": "hy", "baq": "eu", "eus": "eu", "ben": "bn", "bos": "bs", "bul": "bg",
        "cat": "ca", "chi": "zh", "zho": "zh", "hrv": "hr", "cze": "cs", "ces": "cs", "dan": "da", "dut": "nl", "nld": "nl", "eng": "en", "est": "et",
        "fin": "fi", "fre": "fr", "fra": "fr", "geo": "ka", "kat": "ka", "ger": "de", "deu": "de", "glg": "gl", "gre": "el", "ell": "el", "heb": "he",
        "hin": "hi", "hun": "hu", "ice": "is", "isl": "is", "ind": "id", "gle": "ga", "ita": "it", "jpn": "ja", "kan": "kn", "kaz": "kk", "kor": "ko",
        "lav": "lv", "lit": "lt", "mac": "mk", "mkd": "mk", "may": "ms", "msa": "ms", "mal": "ml", "mar": "mr", "mon": "mn", "nob": "nb", "nno": "nn",
        "nor": "no", "per": "fa", "fas": "fa", "pol": "pl", "por": "pt", "pan": "pa", "rum": "ro", "ron": "ro", "rus": "ru", "srp": "sr", "slo": "sk",
        "slk": "sk", "slv": "sl", "spa": "es", "swa": "sw", "swe": "sv", "tam": "ta", "tel": "te", "tha": "th", "tur": "tr", "ukr": "uk", "urd": "ur",
        "vie": "vi", "wel": "cy", "cym": "cy", "xho": "xh", "zul": "zu", "sot": "st", "tsn": "tn",
    ]

    /// Every match of a pattern: the whole of it, and then its groups.
    static func groups(_ pattern: String, in text: String) -> [[String]] {
        guard let pattern = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { match in
            (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : whole.substring(with: match.range(at: $0)) }
        }
    }

    /// A comma after the last item is easily left behind when a file is edited by hand, and iOS 12 does not accept it.
    static func withoutSpareCommas(_ file: Data) -> Data {
        var kept = [UInt8]()
        kept.reserveCapacity(file.count)
        var (isText, isEscaped) = (false, false)
        for byte in file {
            if isText {
                if isEscaped { isEscaped = false } else if byte == UInt8(ascii: "\\") { isEscaped = true } else if byte == UInt8(ascii: "\"") { isText = false }
            } else if byte == UInt8(ascii: "\"") {
                isText = true
            } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                if let last = kept.lastIndex(where: { $0 > 32 }), kept[last] == UInt8(ascii: ",") { kept.remove(at: last) }
            }
            kept.append(byte)
        }
        return Data(kept)
    }

    /// The number that a server answers with, without fetching what comes after it. Nil without an answer.
    static func status(_ request: URLRequest) -> Int? { try? response(to: request, limit: 20, follows: true).statusCode }

    /// The start of a server's answer, without fetching what comes after it. A redirect is an answer too, unless this `follows` it.
    static func response(to request: URLRequest, limit: Double = 60, follows: Bool = false) throws -> HTTPURLResponse {
        let asker = StatusAsker(follows)
        let session = URLSession(configuration: .ephemeral, delegate: asker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        guard asker.done.wait(timeout: .now() + limit) == .success else { throw URLError(.timedOut) }
        guard let response = asker.response else { throw asker.error ?? URLError(.badServerResponse) }
        return response
    }

    private final class StatusAsker: NSObject, URLSessionDataDelegate {
        let done = DispatchSemaphore(value: 0)
        private(set) var response: HTTPURLResponse?
        private(set) var error: Error?
        private let follows: Bool

        init(_ follows: Bool) { self.follows = follows }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if !follows { self.response = response }
            completionHandler(follows ? request : nil)
            if !follows { done.signal() }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            if self.response == nil { self.response = response as? HTTPURLResponse }
            completionHandler(.cancel)
            done.signal()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            self.error = error
            done.signal()
        }
    }
}

extension URLSession {
    /// Waits for the answer, so this must not run on the main thread.
    func answer(to request: URLRequest) throws -> (Data, URLResponse) {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let done = DispatchSemaphore(value: 0)
        var result: Result<(Data, URLResponse), Error> = .failure(URLError(.unknown))
        dataTask(with: request) { data, response, error in
            if let data, let response { result = .success((data, response)) } else if let error { result = .failure(error) }
            done.signal()
        }.resume()
        done.wait()
        return try result.get()
    }
}

extension URL {
    func adding(path: String, isFolder: Bool = false) -> URL { appendingPathComponent(path, isDirectory: isFolder) }

    func adding(queryItems: [URLQueryItem]) -> URL {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return self }
        parts.queryItems = (parts.queryItems ?? []) + queryItems
        // A plus sign would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url ?? self
    }

    mutating func add(queryItems: [URLQueryItem]) { self = adding(queryItems: queryItems) }
}

extension HTTPURLResponse {
    /// Servers write the names in capitals or not.
    func header(_ name: String) -> String? {
        allHeaderFields.first { ($0.key as? String)?.lowercased() == name.lowercased() }?.value as? String
    }
}

/// Saved with a paired Apple TV by the main app. This one does not switch Apple TVs on, so it only has to know its shape.
struct AppleRemoteKey: Codable, Equatable {
    var id: String
    var secret: Data
    var tv: Data
}
