import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct PortableBackupSheet: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var showingImporter = false
    @State private var exportURL: URL?
    @State private var showingExporter = false
    @State private var status: String?
    @State private var isError = false
    @State private var drive = GoogleDriveBackup()
    @State private var cloudWorking = false
    @State private var cloudMessage: String?
    @State private var googleEmail: String?
    @State private var firebase = FirebaseCloudSync()
    @State private var syncPassphrase = ""
    @State private var firebaseWorking = false
    @State private var firebaseMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Portable backup") {
                    SecureField("Backup passphrase", text: $passphrase)
                    SecureField("Confirm passphrase (export only)", text: $confirmation)
                    Text("Use at least 8 characters. Keep this passphrase safe: it is required to restore the backup on another device.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        Task { await exportBackup() }
                    } label: {
                        Label("Export .fwvault", systemImage: "square.and.arrow.up")
                    }
                    .disabled(working || passphrase.utf8.count < 8 || passphrase != confirmation)
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Restore .fwvault", systemImage: "square.and.arrow.down")
                    }
                    .disabled(working || passphrase.isEmpty)
                }
                Section("Google Drive") {
                    if !drive.isConfigured {
                        Text("Cloud backup needs an iOS OAuth client ID. See IOS_GOOGLE_SETUP.md.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if drive.isSignedIn {
                        Label(googleEmail ?? "Google account connected", systemImage: "checkmark.icloud")
                        Button("Back up to Google Drive") {
                            Task {
                                cloudWorking = true
                                defer { cloudWorking = false }
                                do { try await drive.backup(vault: vault); cloudMessage = "Cloud backup completed." }
                                catch { cloudMessage = error.localizedDescription }
                            }
                        }.disabled(cloudWorking)
                        Button("Restore from Google Drive") {
                            Task {
                                cloudWorking = true
                                defer { cloudWorking = false }
                                do {
                                    let result = try await drive.restore(vault: vault)
                                    cloudMessage = "Restored \(result.files) files and \(result.folders) folders."
                                } catch { cloudMessage = error.localizedDescription }
                            }
                        }.disabled(cloudWorking)
                        Button("Sign out", role: .destructive) {
                            do { try drive.signOut(); googleEmail = nil; cloudMessage = "Signed out." }
                            catch { cloudMessage = error.localizedDescription }
                        }
                    } else {
                        Button("Sign in with Google") {
                            Task {
                                cloudWorking = true
                                defer { cloudWorking = false }
                                do { googleEmail = try await drive.signIn(); cloudMessage = "Google account connected." }
                                catch { cloudMessage = error.localizedDescription }
                            }
                        }.disabled(cloudWorking || !drive.isConfigured)
                    }
                    if cloudWorking { ProgressView("Contacting Google…") }
                    if let cloudMessage { Text(cloudMessage).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("Firebase Cloud Sync") {
                    if !firebase.isConfigured {
                        Text("Firebase project configuration is missing.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if firebase.isSignedIn {
                        Label("Firebase account connected", systemImage: "arrow.triangle.2.circlepath.icloud")
                        SecureField("Cross-device sync passphrase", text: $syncPassphrase)
                        Button("Save sync passphrase") {
                            Task {
                                firebaseWorking = true
                                defer { firebaseWorking = false }
                                do {
                                    try firebase.setSyncPassphrase(syncPassphrase)
                                    let result = try await firebase.syncNow(vault: vault)
                                    firebaseMessage = "Passphrase saved. Sync complete: \(result.uploaded) uploaded, \(result.downloaded) downloaded, \(result.metadataOnly) metadata-only."
                                } catch { firebaseMessage = error.localizedDescription }
                            }
                        }.disabled(firebaseWorking || syncPassphrase.utf8.count < 8)
                        Button("Sync now") {
                            Task {
                                firebaseWorking = true
                                defer { firebaseWorking = false }
                                do {
                                    let result = try await firebase.syncNow(vault: vault)
                                    firebaseMessage = "Sync complete: \(result.uploaded) uploaded, \(result.downloaded) downloaded, \(result.metadataOnly) waiting for a sync passphrase."
                                } catch { firebaseMessage = error.localizedDescription }
                            }
                        }.disabled(firebaseWorking)
                        Button("Disconnect Firebase", role: .destructive) {
                            firebase.signOut()
                            firebaseMessage = "Firebase disconnected."
                        }
                    } else {
                        Button("Connect Firebase with Google") {
                            Task {
                                firebaseWorking = true
                                defer { firebaseWorking = false }
                                do {
                                    if !drive.isSignedIn { _ = try await drive.signIn() }
                                    let token = try await drive.firebaseAccessToken()
                                    try await firebase.connect(googleAccessToken: token)
                                    let result = try await firebase.syncNow(vault: vault)
                                    firebaseMessage = "Connected and synced: \(result.uploaded) uploaded, \(result.downloaded) downloaded, \(result.metadataOnly) metadata-only.";
                                } catch { firebaseMessage = error.localizedDescription }
                            }
                        }.disabled(firebaseWorking || !drive.isConfigured)
                    }
                    if firebaseWorking { ProgressView("Syncing…") }
                    if let firebaseMessage { Text(firebaseMessage).font(.footnote).foregroundStyle(.secondary) }
                }
                if working { ProgressView("Working…") }
                if let status {
                    Section { Text(status).foregroundStyle(isError ? .red : .secondary) }
                }
            }
            .navigationTitle("Backup & Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                Task { await restoreBackup(url) }
            }
            .sheet(isPresented: $showingExporter) {
                if let exportURL { DocumentExportPicker(url: exportURL) }
            }
        }
    }

    @MainActor
    private func exportBackup() async {
        guard passphrase == confirmation else { status = "Passphrases do not match."; isError = true; return }
        working = true
        defer { working = false }
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("FileWall-Backup-\(Int(Date().timeIntervalSince1970)).fwvault")
            try await PortableArchiveService(vault: vault).exportArchive(to: url, passphrase: passphrase)
            exportURL = url
            showingExporter = true
            status = "Backup created. Choose where to save it."
            isError = false
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }

    @MainActor
    private func restoreBackup(_ url: URL) async {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        working = true
        defer { working = false }
        do {
            let result = try await PortableArchiveService(vault: vault).restoreArchive(from: url, passphrase: passphrase)
            status = "Restored \(result.files) files and \(result.folders) folders."
            isError = false
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }
}

private struct DocumentExportPicker: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}