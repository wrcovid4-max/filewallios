import SwiftUI

@main
struct FileWallApp: App {
    @StateObject private var appState = AppState()

    init() {
        BackgroundBackup.registerHandler()
        PhoneWatchSession.activateSession()
        VaultService.wipePreviewCache()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
        }
    }
}
