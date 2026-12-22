#if os(iOS)
import CarPlay
import WatchConnectivity

/// Shares file details only (never contents) with Apple Watch and CarPlay.
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()
    static let key = "filewall.bios"
    private var latest: [[String: String]] = []

    func send(_ items: [VaultItem]) {
        latest = items.filter { !$0.hidden && !$0.archived && $0.deletedAt == 0 }
            .sorted { $0.addedAt > $1.addedAt }.prefix(200).map { item in
                let t = Double(item.addedAt)
                return ["name": item.name, "type": "\(item.category)",
                        "size": ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file),
                        "added": Date(timeIntervalSince1970: t > 1e11 ? t / 1000 : t).formatted(date: .abbreviated, time: .omitted)]
            }
        UserDefaults.standard.set(latest, forKey: Self.key)
        guard WCSession.isSupported() else { return }
        if WCSession.default.delegate == nil { WCSession.default.delegate = self; WCSession.default.activate() }
        push()
    }
    private func push() {
        guard WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(["files": latest])
    }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { push() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

final class CarPlayDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController) {
        let files = UserDefaults.standard.array(forKey: WatchSync.key) as? [[String: String]] ?? []
        let rows = files.prefix(CPListTemplate.maximumItemCount).map { f in
            let row = CPListItem(text: f["name"], detailText: f["type"])
            row.handler = { [weak controller] _, done in
                let details = ["type", "size", "added"].map { CPInformationItem(title: $0.capitalized, detail: f[$0]) }
                controller?.pushTemplate(CPInformationTemplate(title: f["name"] ?? "File", layout: .leading, items: details, actions: []), animated: true, completion: nil)
                done()
            }
            return row
        }
        controller.setRootTemplate(CPListTemplate(title: "Files", sections: [CPListSection(items: rows)]), animated: false, completion: nil)
    }
}
#endif
