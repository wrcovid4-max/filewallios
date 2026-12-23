import SwiftUI
import LocalAuthentication

/// Android parity: locks the app with Face ID or the passcode after it leaves the screen.
struct AppLock: ViewModifier {
    @AppStorage("appLock") private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var asked = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if enabled && !unlocked {
                    VStack(spacing: 16) {
                        Image(systemName: "lock.fill").font(.largeTitle)
                        Button("Unlock FileWall") { unlock() }.buttonStyle(.glassProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                    .ignoresSafeArea()
                }
            }
            .onAppear { unlock() }
            .onChange(of: phase) { _, now in
                if now == .background { unlocked = false; asked = false }
                else if now == .active && !asked { unlock() }
            }
    }

    private func unlock() {
        let context = LAContext()
        guard enabled, context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { unlocked = true; return }
        asked = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock FileWall") { @Sendable ok, _ in
            Task { @MainActor in if ok { unlocked = true } }
        }
    }
}

struct SecurityAndStorageSection: View {
    @AppStorage("appLock") private var lock = false
    @Environment(VaultStore.self) private var vault

    private struct Usage: Identifiable { let id: String; let count: Int; let bytes: Int64 }
    private var usage: [Usage] {
        let live = vault.items.filter { !$0.hidden && $0.deletedAt == 0 }
        let grouped: [String: [VaultItem]] = Dictionary(grouping: live) { $0.category }
        let rows: [Usage] = grouped.map { name, items in
            Usage(id: name, count: items.count, bytes: items.reduce(Int64(0)) { $0 + $1.sizeBytes })
        }
        return rows.sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        Section("Security and storage") {
            Toggle("Lock FileWall with Face ID or passcode", isOn: $lock)
            DisclosureGroup("Storage used") {
                ForEach(usage) { row in
                    LabeledContent("\(row.id) (\(row.count))", value: ByteCountFormatter.string(fromByteCount: row.bytes, countStyle: .file))
                }
            }
        }
    }
}
