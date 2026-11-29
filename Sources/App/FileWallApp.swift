import SwiftUI

@main
struct FileWallApp: App {
    @State private var vault = VaultStore()
    @AppStorage("filewall.theme") private var theme = "system"

    var body: some Scene {
        WindowGroup {
            VaultHomeView()
                .environment(vault)
                .tint(Color(red: 0.18, green: 0.43, blue: 0.30))
                .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
        }
    }
}