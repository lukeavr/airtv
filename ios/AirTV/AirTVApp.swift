import SwiftUI

@main
struct AirTVApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var player = PlayerModel.shared
    @StateObject private var wake = WakeTester.shared
    @StateObject private var tv = TVTester.shared

    var body: some Scene {
        WindowGroup {
            CheckView()
                .environmentObject(player)
                .environmentObject(wake)
                .environmentObject(tv)
                .onOpenURL { wake.handleReturn($0) }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        wake.leftScreen()
                        player.enterBackground(keepSound: wake.isOpeningShortcuts)
                    case .inactive:
                        wake.leftScreen()
                    case .active:
                        player.enterForeground()
                        wake.returned()
                    @unknown default:
                        break
                    }
                }
        }
    }
}
