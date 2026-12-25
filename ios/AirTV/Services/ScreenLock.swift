import Foundation

/// Tells when the device is locked, also while AirTV is in the background. The notification is not part of Apple's published
/// tools, which only report a lock some seconds later.
enum ScreenLock {
    static let locked = Notification.Name("AirTVScreenLocked")

    static func watch() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in DispatchQueue.main.async { NotificationCenter.default.post(name: ScreenLock.locked, object: nil) } },
            "com.apple.springboard.lockcomplete" as CFString, nil, .deliverImmediately
        )
    }
}
