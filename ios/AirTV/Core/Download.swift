import Foundation

/// One download in TorBox, with the fields AirTV uses.
struct Download: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        var id: Int
        /// The path inside the download, such as `Holiday/Part 1.mkv`.
        var path: String
        var size: Int64
        /// Infected files are never shown.
        var infected = false
        var zipped = false
    }

    var kind: FileID.Kind
    var id: Int
    var name: String
    var added: Date
    var ready: Bool
    var files: [File]
}

/// Reads TorBox's replies. Every field except the IDs can be missing, so one odd item never stops the library loading.
enum TorBoxReply {
    struct Failure: Error, Equatable {
        /// TorBox's own code, such as `BAD_TOKEN`, or empty if there was none.
        var code: String
        var detail: String
    }

    /// Returns the `data` part of a reply.
    static func data(_ body: Data) throws -> Any {
        guard let reply = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw Failure(code: "", detail: "")
        }
        guard reply["success"] as? Bool == true else {
            throw Failure(code: reply["error"] as? String ?? "", detail: reply["detail"] as? String ?? "")
        }
        return reply["data"] ?? []
    }

    /// Returns the downloads on one page, and how many items the page had.
    static func downloads(_ data: Any, kind: FileID.Kind) -> (downloads: [Download], count: Int) {
        let items = data as? [Any] ?? []
        return (items.compactMap { ($0 as? [String: Any]).flatMap { download($0, kind: kind) } }, items.count)
    }

    private static func download(_ item: [String: Any], kind: FileID.Kind) -> Download? {
        guard let id = whole(item["id"]) else { return nil }
        let files = (item["files"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.compactMap { file -> Download.File? in
            guard let id = whole(file["id"]) else { return nil }
            let path = file["name"] as? String ?? file["short_name"] as? String ?? ""
            guard !path.isEmpty else { return nil }
            return Download.File(
                id: id,
                path: path,
                size: Int64(whole(file["size"]) ?? 0),
                infected: file["infected"] as? Bool ?? false,
                zipped: file["zipped"] as? Bool ?? false
            )
        }
        return Download(
            kind: kind,
            id: id,
            name: item["name"] as? String ?? "Untitled",
            added: date(item["created_at"]) ?? date(item["updated_at"]) ?? .distantPast,
            ready: item["download_present"] as? Bool ?? false,
            files: files
        )
    }

    private static func whole(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init)
    }

    /// TorBox's times are in UTC, with or without parts of a second.
    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String, text.count >= 19 else { return nil }
        return try? Date("\(text.prefix(19).replacingOccurrences(of: " ", with: "T"))Z", strategy: .iso8601)
    }
}
