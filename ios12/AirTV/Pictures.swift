import UIKit

/// Posters and other pictures. The files are kept on the device, and only a few decoded ones in memory, because this iPad has little of it.
enum Pictures {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.default
        settings.urlCache = URLCache(memoryCapacity: 4_000_000, diskCapacity: 200_000_000, diskPath: "pictures")
        settings.requestCachePolicy = .returnCacheDataElseLoad
        settings.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: settings)
    }()

    private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 50_000_000
        return cache
    }()

    static func kept(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    static func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    static func load(_ url: URL, done: @escaping (UIImage) -> Void) -> URLSessionDataTask {
        let task = session.dataTask(with: url) { data, _, _ in
            guard let data, let image = UIImage(data: data) else { return }
            // Drawn once here, so that scrolling does not wait for it.
            UIGraphicsBeginImageContextWithOptions(image.size, true, 1)
            image.draw(at: .zero)
            let drawn = UIGraphicsGetImageFromCurrentImageContext() ?? image
            UIGraphicsEndImageContext()
            memory.setObject(drawn, forKey: url as NSURL, cost: Int(image.size.width * image.size.height) * 4)
            DispatchQueue.main.async { done(drawn) }
        }
        task.resume()
        return task
    }
}

/// Shows a picture of The Movie Database once it has arrived.
final class PictureView: UIImageView {
    private var task: URLSessionDataTask?
    private var wanted: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        backgroundColor = Theme.card
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ path: String?, _ size: MovieDatabase.PictureSize) {
        let url = path.flatMap { MovieDatabase.picture($0, size) }
        guard url != wanted || image == nil else { return }
        task?.cancel()
        wanted = url
        guard let url else { return image = nil }
        image = Pictures.kept(url)
        guard image == nil else { return }
        task = Pictures.load(url) { [weak self] in
            guard let self, self.wanted == url else { return }
            self.image = $0
        }
    }
}
