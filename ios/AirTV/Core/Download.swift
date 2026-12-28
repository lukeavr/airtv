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
    /// The torrent's hash, in lowercase hex, when TorBox gives one.
    var hash: String? = nil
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
            files: files,
            hash: (item["hash"] as? String)?.lowercased()
        )
    }

    /// What TorBox says after a torrent was added: its ID, its queued ID when queued, and, when asked for, its downloads.
    struct Created: Equatable, Sendable {
        var id: Int?
        var queuedId: Int?
        var hash: String?
        var name: String?
        var ready: Bool?
        var files: [RawFile]
    }

    /// A file as TorBox lists it, before it is put in the library.
    struct RawFile: Equatable, Sendable {
        var id: Int
        var path: String
        var size: Int64
        var infected: Bool
        var zipped: Bool
    }

    /// Reads the `data` of `createtorrent`. It holds the torrent, or the torrent in `details` when asked for.
    static func created(_ data: Any) -> Created? {
        guard let item = data as? [String: Any] else { return nil }
        return created(item)
    }

    private static func created(_ item: [String: Any]) -> Created {
        let details = item["details"] as? [String: Any]
        let object = details ?? item
        let id = whole(object["id"]) ?? whole(object["torrent_id"]) ?? whole(item["torrent_id"])
        let files = (object["files"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.compactMap { file -> RawFile? in
            guard let fileId = whole(file["id"]) else { return nil }
            let path = file["name"] as? String ?? file["short_name"] as? String ?? ""
            guard !path.isEmpty else { return nil }
            return RawFile(id: fileId, path: path, size: Int64(whole(file["size"]) ?? 0), infected: file["infected"] as? Bool ?? false, zipped: file["zipped"] as? Bool ?? false)
        }
        let hash = (object["hash"] as? String)?.lowercased() ?? (item["hash"] as? String)?.lowercased()
        let name = object["name"] as? String ?? item["name"] as? String
        let ready = object["download_present"] as? Bool
        let queuedId = whole(item["queued_id"])
        return Created(id: id, queuedId: queuedId, hash: hash, name: name, ready: ready, files: files)
    }

    /// The hashes that TorBox has cached. `format=list` answers with a list, `format=object` with a dictionary keyed by hash.
    static func cached(_ data: Any) -> Set<String> {
        var found: Set<String> = []
        if let list = data as? [Any] {
            for item in list {
                if let text = item as? String { found.insert(text.lowercased()) }
                else if let object = item as? [String: Any], let hash = object["hash"] as? String { found.insert(hash.lowercased()) }
            }
        } else if let object = data as? [String: Any] {
            for (hash, value) in object {
                // Some answers hold null or an empty object for a hash that is not cached.
                if value is NSNull { continue }
                if let dictionary = value as? [String: Any], dictionary.isEmpty { continue }
                found.insert(hash.lowercased())
            }
        }
        return found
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
