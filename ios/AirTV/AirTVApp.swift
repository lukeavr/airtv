import SwiftUI

@main
struct AirTVApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel.shared

    init() {
        // The player starts with the app, so that the first video opens sooner.
        _ = PlayerModel.shared
        ScreenLock.watch()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reset") { AppModel.shared.clearSavedData() }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.refreshIfOld() }
                TraktStore.shared.returned()
                TVModel.shared.returned()
                TVControls.shared.returned()
            }
        }
    }
}
