import SwiftUI

@main
struct AirTVApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel.shared

    init() {
        // The player starts with the app, so that the first video opens sooner.
        _ = PlayerModel.shared
        ScreenLock.watch()
        SharedPlayer.shared.start()
        OtherDevices.shared.start()
        #if DEBUG
        // The notice about a new icon would cover the screens that the tests look at.
        if ProcessInfo.processInfo.environment["AIRTV_TORBOX"] != nil { Appearance.shared.changesIcon = false }
        if ProcessInfo.processInfo.arguments.contains("-reset") { AppModel.shared.clearSavedData() }
        if ProcessInfo.processInfo.arguments.contains("-wallpaper") { Task { await Appearance.shared.useSampleWallpaper() } }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { TVModel.shared.left() }
            if phase == .active {
                Task { await model.refreshIfOld() }
                TraktStore.shared.returned()
                TVModel.shared.returned()
                if model.settings.youTube { YouTubeOnTV.shared.returned() }
                OtherDevices.shared.returned()
                TVControls.shared.returned()
                Appearance.shared.updateIcon()
                // Some devices on iOS 27 do not list an app's actions in Shortcuts. This asks for them to be read again.
                AirTVShortcuts.updateAppShortcutParameters()
            }
        }
    }
}
