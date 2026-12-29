import Darwin
import Foundation
import Network

/// The network-wide wake signal. Later versions of iOS only let an app send it with Apple's permission.
enum Wake {
    /// The 12 letters and digits of a MAC address as bytes, however they are written.
    static func bytes(_ address: String) -> [UInt8]? {
        let digits = Array(address.filter { $0.isHexDigit })
        guard digits.count == 12 else { return nil }
        return stride(from: 0, to: 12, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
    }

    /// How many of the signals iOS accepted, and the first error.
    static func send(_ mac: [UInt8]) -> (sent: Int, tried: Int, error: Int32) {
        let packet = [UInt8](repeating: 0xFF, count: 6) + (0..<16).flatMap { _ in mac }
        let handle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard handle >= 0 else { return (0, 0, errno) }
        defer { Darwin.close(handle) }
        var yes: Int32 = 1
        setsockopt(handle, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var (sent, tried, failure) = (0, 0, Int32(0))
        for target in targets() {
            for port in [UInt16(9), 7] {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr = target
                let result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(handle, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                tried += 1
                if result == packet.count { sent += 1 } else if failure == 0 { failure = errno }
            }
        }
        return (sent, tried, failure)
    }

    /// The whole network, once in general and once by the address of this Wi-Fi network.
    private static func targets() -> [in_addr] {
        var found = [in_addr(s_addr: UInt32.max)]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return found }
        defer { freeifaddrs(list) }
        var next = list
        while let item = next {
            next = item.pointee.ifa_next
            guard String(cString: item.pointee.ifa_name) == "en0", Int32(item.pointee.ifa_flags) & IFF_BROADCAST != 0,
                  let address = item.pointee.ifa_dstaddr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            found.append(address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr })
        }
        return found
    }

    /// Whether anything answers at LG's own port.
    static func answers(_ host: String, port: Int = 3001, done: @escaping (Bool) -> Void) {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 3001, using: .tcp)
        var finished = false
        func finish(_ result: Bool) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            done(result)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .waiting: finish(false)
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { finish(false) }
    }
}

/// Finds TVs on which AirTV is open.
final class TVFinder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var found: (Found) -> Void = { _ in }

    struct Found {
        var name: String
        var host: String
        var port: Int
        /// `appletv` for an Apple TV.
        var kind: String?
    }

    /// Calls `found` for each TV.
    func start(found: @escaping (Found) -> Void) {
        self.found = found
        browser.delegate = self
        browser.searchForServices(ofType: "_airtv._tcp.", inDomain: "")
    }

    func stop() {
        browser.stop()
        services.forEach { $0.stop() }
        services = []
        found = { _ in }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceDidResolveAddress(_ service: NetService) {
        for data in service.addresses ?? [] {
            let text: String? = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, raw.count >= MemoryLayout<sockaddr_in>.size,
                      base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family == sa_family_t(AF_INET) else { return nil }
                var address = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var name = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                return inet_ntop(AF_INET, &address, &name, socklen_t(INET_ADDRSTRLEN)).map { String(cString: $0) }
            }
            guard let host = text else { continue }
            let details = service.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
            return found(Found(name: service.name, host: host, port: service.port, kind: details["kind"].flatMap { String(data: $0, encoding: .utf8) }))
        }
    }
}
