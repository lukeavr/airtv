import Foundation

struct Failure: Error {
    /// Safe to show and to put in the report.
    var text: String
}

struct Video {
    var kind: String
    var download: Int
    var file: Int
    var name: String
    var size: Int64

    /// What the name says about the format. The player finds out what it really is.
    var hint: String {
        let name = self.name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        var parts: [String] = []
        if has("2160p", "4k", "uhd") { parts.append("4K") } else if has("1080p") { parts.append("1080p") } else if has("720p") { parts.append("720p") }
        if isHEVC { parts.append("HEVC") } else if has("x264", "h264", "h.264", "avc") { parts.append("H.264") } else if has("av1") { parts.append("AV1") }
        if isTenBit { parts.append("10-bit") }
        parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    var isHEVC: Bool { ["x265", "h265", "h.265", "hevc"].contains { name.lowercased().contains($0) } }
    var isTenBit: Bool { ["10bit", "10-bit", "10 bit", "hdr", "hi10"].contains { name.lowercased().contains($0) } }
    var isH264: Bool { ["x264", "h264", "h.264", "avc"].contains { name.lowercased().contains($0) } }
}

/// Calls to TorBox. Its addresses hold the key, so they are never put in the report.
struct TorBox {
    var key: String

    private static let endings: Set<String> = ["mkv", "mp4", "m4v", "mov", "avi", "ts", "m2ts", "webm", "wmv", "mpg", "mpeg"]
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 60
        return URLSession(configuration: settings)
    }()

    func videos(done: @escaping (Result<[Video], Failure>) -> Void) {
        let group = DispatchGroup()
        var found: [Video] = []
        var failure: Failure?
        for (kind, path) in [("torrent", "torrents"), ("usenet", "usenet"), ("webdl", "webdl")] {
            group.enter()
            call("\(path)/mylist", ["limit": "1000"]) { result in
                switch result {
                case .success(let data): found += Self.videos(data, kind: kind)
                case .failure(let error): failure = error
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if found.isEmpty, let failure = failure { return done(.failure(failure)) }
            done(.success(found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }))
        }
    }

    private static func videos(_ data: Any, kind: String) -> [Video] {
        (data as? [[String: Any]] ?? []).flatMap { item -> [Video] in
            guard let id = (item["id"] as? NSNumber)?.intValue else { return [] }
            return (item["files"] as? [[String: Any]] ?? []).compactMap { file in
                guard let number = (file["id"] as? NSNumber)?.intValue, let path = (file["name"] ?? file["short_name"]) as? String else { return nil }
                let name = (path as NSString).lastPathComponent
                guard endings.contains((name as NSString).pathExtension.lowercased()) else { return nil }
                return Video(kind: kind, download: id, file: number, name: name, size: (file["size"] as? NSNumber)?.int64Value ?? 0)
            }
        }
    }

    func link(_ video: Video, done: @escaping (Result<URL, Failure>) -> Void) {
        let (path, name) = video.kind == "torrent" ? ("torrents", "torrent_id") : video.kind == "usenet" ? ("usenet", "usenet_id") : ("webdl", "web_id")
        call("\(path)/requestdl", ["token": key, name: "\(video.download)", "file_id": "\(video.file)"]) { result in
            done(result.flatMap { data in
                (data as? String).flatMap { URL(string: $0) }.map { .success($0) } ?? .failure(Failure(text: "TorBox gave no link"))
            })
        }
    }

    /// TorBox's own stream for browsers. `height` is one of 720 or 1080, or nil for the original size.
    func stream(_ video: Video, height: Int?, done: @escaping (Result<(link: URL, about: String), Failure>) -> Void) {
        var query = [
            "id": "\(video.download)", "file_id": "\(video.file)", "chosen_audio_index": "0",
            "type": video.kind == "webdl" ? "webdownload" : video.kind,
        ]
        if let height = height { query["chosen_resolution_index"] = height == 720 ? "4" : "5" }
        call("stream/createstream", query) { result in
            done(result.flatMap { data in
                guard let object = data as? [String: Any], let text = object["hls_url"] as? String, let link = URL(string: text) else {
                    let names = (data as? [String: Any])?.keys.sorted().joined(separator: ", ") ?? "no fields"
                    return .failure(Failure(text: "TorBox gave no stream (\(names))"))
                }
                let picture = (object["metadata"] as? [String: Any])?["video"] as? [String: Any] ?? [:]
                let about = [
                    "source \(picture["codec"] ?? "?") \(picture["width"] ?? "?")x\(picture["height"] ?? "?") \(picture["pixel_format"] ?? "?")",
                    "needs converting \(object["needs_transcoding"] ?? "?")", "converting \(object["is_transcoding"] ?? "?")",
                ].joined(separator: ", ")
                return .success((link, about))
            })
        }
    }

    private func call(_ path: String, _ query: [String: String], done: @escaping (Result<Any, Failure>) -> Void) {
        var parts = URLComponents(string: "https://api.torbox.app/v1/api/\(path)")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        Self.session.dataTask(with: request) { data, response, error in
            let result: Result<Any, Failure>
            if let error = error {
                result = .failure(Failure(text: "no connection to TorBox (\((error as NSError).code))"))
            } else if let object = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
                      object["success"] as? Bool == true, let content = object["data"], !(content is NSNull) {
                result = .success(content)
            } else {
                let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                let code = object?["error"] as? String ?? "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                result = .failure(Failure(text: "TorBox refused: \(code)"))
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }
}

/// Whether this old iPad still trusts the services AirTV uses.
enum ServiceCheck {
    private static let hosts = [
        "api.torbox.app", "api.themoviedb.org", "image.tmdb.org", "api.trakt.tv", "api.theintrodb.org", "api.skipdb.tv", "api.introdb.app",
        "opensubtitles-v3.strem.io",
    ]

    static func run(done: @escaping () -> Void) {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: settings)
        let group = DispatchGroup()
        var results: [String: String] = [:]
        for host in hosts {
            group.enter()
            session.dataTask(with: URL(string: "https://\(host)/")!) { _, response, error in
                DispatchQueue.main.async {
                    // Any answer will do. Only the secure connection is tested.
                    results[host] = response != nil ? "secure connection works" : "FAILED (\((error as NSError?)?.code ?? 0))"
                    group.leave()
                }
            }.resume()
        }
        group.notify(queue: .main) {
            for host in hosts { Report.add("Service \(host): \(results[host] ?? "?")") }
            session.finishTasksAndInvalidate()
            done()
        }
    }
}
