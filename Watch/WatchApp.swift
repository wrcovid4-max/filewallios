import SwiftUI
import WatchConnectivity
@main struct FileWallWatch: App {
    @State private var store = Store()
    var body: some Scene { WindowGroup { FilesView(store: store) } }
}
@MainActor @Observable final class Store: NSObject, WCSessionDelegate {
    var files: [[String: String]] = []
    override init() { super.init(); WCSession.default.delegate = self; WCSession.default.activate() }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { take(session.receivedApplicationContext) }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { take(context) }
    nonisolated private func take(_ context: [String: Any]) {
        guard let list = context["files"] as? [[String: String]] else { return }
        Task { @MainActor in self.files = list }
    }
}
struct FilesView: View {
    let store: Store
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List(store.files.filter { query.isEmpty || ($0["name"] ?? "").localizedCaseInsensitiveContains(query) }, id: \.self) { f in
                NavigationLink(f["name"] ?? "File") {
                    List {
                        ForEach(["name", "type", "size", "added"], id: \.self) { key in
                            VStack(alignment: .leading) { Text(key.capitalized).font(.caption2).foregroundStyle(.secondary); Text(f[key] ?? "—") }
                        }
                    }.navigationTitle("About")
                }
            }
            .navigationTitle("Files")
            .searchable(text: $query)
            .overlay { if store.files.isEmpty { Text("Open FileWall on your iPhone").multilineTextAlignment(.center) } }
        }
    }
}
