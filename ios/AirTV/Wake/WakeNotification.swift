import UserNotifications

/// Sends the notification that the automation in Shortcuts listens for.
final class WakeNotification: NSObject, UNUserNotificationCenterDelegate {
    enum Style: String, CaseIterable, Identifiable {
        case silent = "Silent"
        case banner = "Banner"
        var id: String { rawValue }
    }

    static let shared = WakeNotification()
    static let title = "AirTV wake"
    private static let styleKey = "style"

    private let center = UNUserNotificationCenter.current()

    override private init() {
        super.init()
        center.delegate = self
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert])) ?? false
    }

    func send(_ style: Style) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = Self.title
        content.body = "Switching on the TV"
        content.interruptionLevel = style == .silent ? .passive : .active
        content.userInfo = [Self.styleKey: style.rawValue]
        let id = UUID().uuidString
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        } catch {
            return false
        }
        Task {
            try? await Task.sleep(for: .seconds(20))
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let style = notification.request.content.userInfo[Self.styleKey] as? String
        return style == Style.banner.rawValue ? [.banner, .list] : [.list]
    }
}
