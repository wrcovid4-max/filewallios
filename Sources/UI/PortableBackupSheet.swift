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