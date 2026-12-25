import Foundation

struct Video: Identifiable, Equatable, Hashable, Sendable {
    var id: FileID
    var title: String
    var fileName: String
    var size: Int64
    var added: Date
    /// The folder it is in, even when the library shows the video by itself.
    var folder: String
    var folderName: String
    /// The download's name and the folders inside it.
    var path: [String] = []
}

/// A file that is not a video, shown greyed out when hidden files are switched on.
struct OtherFile: Identifiable, Equatable, Hashable, Sendable {
    var id: FileID
    var name: String
    var size: Int64
    var added: Date
}

struct Folder: Identifiable, Equatable, Hashable, Sendable {
    /// Its download and the path inside it, such as `torrent:123/Season 1`.
    var id: String
    var name: String
    var originalName: String
    var added: Date
    var items: [LibraryItem] = []

    var videoCount: Int { items.reduce(0) { $0 + $1.videoCount } }
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

enum LibraryItem: Identifiable, Equatable, Hashable, Sendable {
    case folder(Folder)
    case video(Video)
    case other(OtherFile)

    var id: String {
        switch self {
        case .folder(let folder): folder.id
        case .video(let video): video.id.description
        case .other(let file): file.id.description
        }
    }

    var name: String {
        switch self {
        case .folder(let folder): folder.name
        case .video(let video): video.title
        case .other(let file): file.name
        }
    }

    var added: Date {
        switch self {
        case .folder(let folder): folder.added
        case .video(let video): video.added
        case .other(let file): file.added
        }
    }

    var size: Int64 {
        switch self {
        case .folder(let folder): folder.size
        case .video(let video): video.size
        case .other(let file): file.size
        }
    }

    fileprivate var videoCount: Int {
        switch self {
        case .folder(let folder): folder.videoCount
        case .video: 1
        case .other: 0
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable, Sendable {
    case name, added, size

    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .added: "Date added"
        case .size: "Size"
        }
    }

    func sorted(_ items: [LibraryItem]) -> [LibraryItem] {
        items.sorted { first, second in
            switch self {
            case .name:
                if first.isFolder != second.isFolder { return first.isFolder }
            case .added:
                if first.added != second.added { return first.added > second.added }
            case .size:
                if first.size != second.size { return first.size > second.size }
            }
            return Library.inOrder(first.name, second.name)
        }
    }
}

extension SortOrder {
    func sorted(_ cards: [TitleCard]) -> [TitleCard] {
        switch self {
        // The catalogue is already in name order.
        case .name: cards
        case .added: cards.sorted { ($0.added, $1.name) > ($1.added, $0.name) }
        case .size: cards.sorted { ($0.size, $1.name) > ($1.size, $0.name) }
        }
    }
}

private extension LibraryItem {
    var isFolder: Bool {
        if case .folder = self { true } else { false }
    }
}

/// Names prepared once, so that searching thousands of videos keeps up with typing.
struct SearchIndex: Sendable {
    private var entries: [(names: String, item: LibraryItem)] = []

    init(_ library: Library) {
        entries = library.allFolders.filter { $0.videoCount > 0 }
            .map { (Self.plain("\($0.name) \($0.originalName)"), .folder($0)) }
        entries += library.videos.values.map { (Self.plain("\($0.title) \($0.fileName) \($0.folderName)"), .video($0)) }
    }

    /// Videos and folders that contain every word typed.
    func search(_ text: String) -> [LibraryItem] {
        let words = Self.plain(text).split(separator: " ")
        guard !words.isEmpty else { return [] }
        return SortOrder.name.sorted(entries.filter { entry in words.allSatisfy { entry.names.contains($0) } }.map(\.item))
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// Everything that can be watched, arranged in folders.
struct Library: Equatable, Sendable {
    private(set) var items: [LibraryItem] = []
    private(set) var videos: [FileID: Video] = [:]
    private var folders: [String: Folder] = [:]
    private var subtitles: [String: [Subtitle]] = [:]

    /// A separate subtitle file.
    struct Subtitle: Equatable, Hashable, Sendable {
        var id: FileID
        var name: String
    }

    static let recentLimit = 50
    static let nextLimit = 50
    private static let sampleSize = 300_000_000
    private static let videoTypes: Set = ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts", "mpg", "mpeg", "wmv", "flv"]

    init() {}

    init(_ downloads: [Download], showHidden: Bool = false) {
        items = downloads.filter(\.ready).compactMap { add($0, showHidden: showHidden) }
    }

    func folder(_ id: String) -> Folder? { folders[id] }
    var allFolders: some Collection<Folder> { folders.values }

    var recentlyAdded: [Video] {
        Array(videos.values.sorted { ($0.added, $1.title) > ($1.added, $0.title) }.prefix(Self.recentLimit))
    }

    /// The videos after this one in its folder, in name order.
    func following(_ video: Video) -> [Video] {
        let all = videosInFolder(video.folder).sorted { Self.inOrder($0.title, $1.title) }
        guard let index = all.firstIndex(where: { $0.id == video.id }) else { return [] }
        return Array(all[(index + 1)...].prefix(Self.nextLimit))
    }

    /// SRT files that belong to a video: those that start with its name, or all of them if it is the only video there.
    func subtitles(for video: Video) -> [Subtitle] {
        let all = subtitles[video.folder] ?? []
        if videosInFolder(video.folder).count == 1 { return all }
        let start = (video.fileName as NSString).deletingPathExtension.lowercased()
        return all.filter { $0.name.lowercased().hasPrefix(start) }
    }

    static func inOrder(_ first: String, _ second: String) -> Bool {
        first.localizedStandardCompare(second) == .orderedAscending
    }

    private func videosInFolder(_ id: String) -> [Video] { videos.values.filter { $0.folder == id } }

    // MARK: Building

    private mutating func add(_ download: Download, showHidden: Bool) -> LibraryItem? {
        let rootID = "\(download.kind.rawValue):\(download.id)"
        var tree = [String: [LibraryItem]]()
        var paths: Set = [""]
        var folderNames = [String: String]()
        for file in download.files where !file.infected {
            var parts = file.path.split(separator: "/").map(String.init)
            if parts.count > 1, parts[0] == download.name { parts.removeFirst() }
            guard let name = parts.popLast() else { continue }
            let path = parts.joined(separator: "/")
            let folderID = path.isEmpty ? rootID : "\(rootID)/\(path)"
            let id = FileID(kind: download.kind, download: download.id, file: file.id)
            let type = (name as NSString).pathExtension.lowercased()
            if type == "srt", !file.zipped { subtitles[folderID, default: []].append(Subtitle(id: id, name: name)) }
            let isVideo = Self.videoTypes.contains(type) && !file.zipped
            let isSample = file.size < Self.sampleSize && Self.isSample(file.path)
            let item: LibraryItem
            if isVideo, showHidden || !isSample {
                let folderName = parts.last ?? download.name
                let tidyFolder = folderNames[folderName] ?? Title.tidy(folder: folderName)
                folderNames[folderName] = tidyFolder
                let video = Video(
                    id: id,
                    title: Title.tidy(file: name),
                    fileName: name,
                    size: file.size,
                    added: download.added,
                    folder: folderID,
                    folderName: tidyFolder,
                    path: [download.name] + parts
                )
                videos[id] = video
                item = .video(video)
            } else if showHidden {
                item = .other(OtherFile(id: id, name: name, size: file.size, added: download.added))
            } else {
                continue
            }
            tree[path, default: []].append(item)
            for count in 0...parts.count { paths.insert(parts.prefix(count).joined(separator: "/")) }
        }
        guard !tree.isEmpty else { return nil }

        // The deepest folders are made first, so that each can be placed in its parent.
        for path in paths.sorted(by: { $0.split(separator: "/").count > $1.split(separator: "/").count }) where !path.isEmpty {
            let name = (path as NSString).lastPathComponent
            let folder = Folder(
                id: "\(rootID)/\(path)", name: Title.tidy(folder: name), originalName: name, added: download.added, items: tree[path] ?? []
            )
            folders[folder.id] = folder
            tree[(path as NSString).deletingLastPathComponent, default: []].append(.folder(folder))
        }
        let root = Folder(
            id: rootID, name: Title.tidy(folder: download.name), originalName: download.name, added: download.added, items: tree[""] ?? []
        )
        // A download that holds only one video appears as that video.
        if let only = Self.onlyVideo(root.items) { return .video(only) }
        folders[rootID] = root
        return .folder(root)
    }

    /// Whether the path has the separate word "sample".
    private static func isSample(_ path: String) -> Bool {
        path.lowercased().split { !$0.isLetter && !$0.isNumber }.contains("sample")
    }

    private static func onlyVideo(_ items: [LibraryItem]) -> Video? {
        guard items.count == 1 else { return nil }
        switch items[0] {
        case .video(let video): return video
        case .folder(let folder): return onlyVideo(folder.items)
        case .other: return nil
        }
    }
}
