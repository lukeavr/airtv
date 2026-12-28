import UIKit

/// The results, for sharing. They never hold a title, file name, link, key or address.
enum Report {
    private static let name = "report"
    static var changed: () -> Void = {}

    static var lines: [String] { UserDefaults.standard.stringArray(forKey: name) ?? [] }

    static func add(_ line: String) {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss"
        UserDefaults.standard.set(lines + ["\(clock.string(from: Date()))  \(line)"], forKey: name)
        changed()
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: name)
        changed()
    }

    static var text: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "") (\(info["CFBundleVersion"] ?? ""))"
        return ([
            "AirTV Test \(version)",
            "\(model), iOS \(UIDevice.current.systemVersion), \(ProcessInfo.processInfo.physicalMemory / 1_048_576) MB",
            "",
        ] + lines).joined(separator: "\n")
    }

    /// Such as iPad4,1.
    static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The memory that iOS counts against this app, in MB.
    static var memory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "cool"
        case .fair: return "warm"
        case .serious: return "hot"
        case .critical: return "too hot"
        @unknown default: return "unknown"
        }
    }
}
