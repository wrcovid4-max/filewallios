import SwiftUI

@main
struct FileWallApp: App {
    @State private var vault = VaultStore()
    @AppStorage("filewall.theme") private var theme = "system"

    var body: some Scene {
        WindowGroup {
            VaultHomeView()
                .modifier(AppLock())
                .environment(vault)
#if os(iOS)
                .onChange(of: vault.items, initial: true) { _, items in WatchSync.shared.send(items) }
#endif
                .tint(Color(red: 0.18, green: 0.43, blue: 0.30))
                .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
        }
    }
}