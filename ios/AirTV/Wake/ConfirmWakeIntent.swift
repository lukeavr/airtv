import AppIntents

/// The last step of the wake automation in Shortcuts. It tells AirTV that the automation ran.
struct ConfirmWakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Confirm Wake Signal"
    static let description = IntentDescription("Tells AirTV that your wake shortcut has run.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        EventLog.shared.add("Wake: automation ran")
        return .result()
    }
}
