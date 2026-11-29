import SwiftUI

@main
struct FileWallApp: App {
    @State private var vault = VaultStore()

    var body: some Scene {
        WindowGroup {
            VaultHomeView()
                .environment(vault)
                .tint(Color(red: 0.18, green: 0.43, blue: 0.30))
        }
    }
}