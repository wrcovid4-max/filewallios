import SwiftUI

/// Settings section for Firebase cloud sync — the iOS counterpart of Android's "Cloud Sync" card.
/// Drop it into `SecurityView`'s list. Uses the existing Google sign-in (Backup & Sync) so the
/// same Google account maps to the same Firebase uid the Android app uses.
struct CloudSyncSection: View {
    @StateObject private var sync = SyncCoordinator.shared
    @ObservedObject private var auth = GoogleAuth.shared
    @State private var passphrase = ""
    @State private var changing = false

    var body: some View {
        Section {
            if !sync.isAvailable {
                Text("Cloud sync isn't configured.").foregroundStyle(.secondary)
            } else if !auth.isSignedIn {
                Text("Sign in with Google under Backup & Sync to turn on Cloud Sync.")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent("Status", value: sync.statusLine)
                Button {
                    Task { await sync.syncNow() }
                } label: {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                if sync.hasPassphrase && !changing {
                    Label("Sync passphrase set on this device", systemImage: "key.fill")
                    Button("Change passphrase") { changing = true }
                    Button("Stop syncing on this device", role: .destructive) { sync.resetThisDevice() }
                } else {
                    SecureField("Sync passphrase (8+ characters)", text: $passphrase)
                        .textContentType(.password)
                    Button {
                        let value = passphrase
                        passphrase = ""
                        changing = false
                        Task { await sync.setPassphrase(value) }
                    } label: {
                        Label(sync.hasPassphrase ? "Save new passphrase" : "Set passphrase & sync",
                              systemImage: "lock.icloud")
                    }
                    .disabled(passphrase.count < 8)
                }
            }
        } header: {
            Text("Cloud Sync")
        } footer: {
            Text("Syncs your vault with FileWall on Android through Firebase. File contents are encrypted on this device with your sync passphrase before upload — use the same passphrase on every device.")
        }
    }
}
