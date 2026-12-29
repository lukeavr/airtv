import SwiftUI

/// Pictures from The Movie Database, kept in memory and on this device.
@MainActor
enum Pictures {
    private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    private static let disk = URLCache(memoryCapacity: 10_000_000, diskCapacity: 500_000_000, directory: .cachesDirectory.appending(path: "pictures"))

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.default
        settings.urlCache = disk
        settings.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: settings)
    }()

    static func ready(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> UIImage? {
        if let image = ready(url) { return image }
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        memory.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4))
        return image
    }

    private static let frostedCopies = NSCache<NSURL, UIImage>()

    /// The picture frosted and darkened, so that white text can sit on it. It is prepared once, away from the main thread.
    static func frosted(_ url: URL) async -> UIImage? {
        if let ready = frostedCopies.object(forKey: url as NSURL) { return ready }
        guard let picture = await load(url), let made = await Task.detached(priority: .userInitiated, operation: { Frosting.dark(picture) }).value else { return nil }
        frostedCopies.setObject(made, forKey: url as NSURL)
        return made
    }

    static func clear() {
        frostedCopies.removeAllObjects()
        memory.removeAllObjects()
        disk.removeAllCachedResponses()
    }
}

/// Fills its space with a picture, or with a plain tile until there is one.
struct Picture<Empty: View>: View {
    var url: URL?
    @ViewBuilder var empty: Empty
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let shown = image ?? url.flatMap({ Pictures.ready($0) }) {
                    Image(uiImage: shown).resizable().scaledToFill()
                } else {
                    empty
                }
            }
            .clipped()
            .task(id: url) {
                image = nil
                guard let url else { return }
                let loaded = await Pictures.load(url)
                if !Task.isCancelled { image = loaded }
            }
            .accessibilityHidden(true)
    }
}
