import Foundation

/// Fetches one part of a file. A server that would send the whole file instead is refused.
final class Fetch: NSObject, URLSessionDataDelegate {
    private var data = Data()
    private var status = 0
    private let done: (Result<Data, Failure>) -> Void

    static func part(of link: URL, from start: Int64, count: Int, done: @escaping (Result<Data, Failure>) -> Void) {
        var request = URLRequest(url: link)
        request.setValue("bytes=\(start)-\(start + Int64(count) - 1)", forHTTPHeaderField: "Range")
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: settings, delegate: Fetch(done), delegateQueue: .main)
        session.dataTask(with: request).resume()
        session.finishTasksAndInvalidate()
    }

    private init(_ done: @escaping (Result<Data, Failure>) -> Void) { self.done = done }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(status == 206 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { self.data.append(data) }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if status == 206, error == nil { return done(.success(data)) }
        let reason = status == 206 || status == 0 ? "\((error as NSError?)?.code ?? 0)" : "HTTP \(status)"
        done(.failure(Failure(text: "could not read a part of the file (\(reason))")))
    }
}
