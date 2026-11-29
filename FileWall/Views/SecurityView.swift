import SwiftUI
import Charts
import UniformTypeIdentifiers
import FileWallKit

/// The Security section: appearance, storage, inactivity auto-lock, the
/// hidden-vault lock, privacy toggles, local encrypted-archive export/restore,
/// and Google Backup & Sync.
struct SecurityView: View {
    @EnvironmentObject private var app: AppState
    @StateObject private var auth = GoogleAuth.shared
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @AppStorage(Pref.iPadNav) private var navRaw = NavStyle.sidebar.rawValue
    @AppStorage(Pref.appearance) private var appearanceRaw = Appearance.system.rawValue
    @AppStorage(Pref.autoLockSeconds) private var autoLockSeconds = Pref.defaultAutoLockSeconds
    @AppStorage(Pref.allowScreenshots) private var allowScreenshots = false
    @AppStorage(Pref.watchSync) private var watchSync = Pref.defaultWatchSync
    @AppStorage(Pref.documentPreviews) private var documentPreviews = Pref.defaultDocumentPreviews
    @AppStorage(Pref.dailyBackup) private var dailyBackup = false
    @AppStorage(AIConsent.allFilesKey) private var aiAllowAll = false

    @State private var storage: StorageBreakdown?
    @State private var backupStatus: String?
    @State private var working = false

    // Local archive export / import
    @State private var showExportPassphrase = false
    @State private var exportPassphrase = ""
    @State private var exportedArchive: IdentifiableURL?
    @State private var showImportPicker = false
    @State private var pendingImportURL: URL?
    @State private var showImportPassphrase = false
    @State private var importPassphrase = ""

    var body: some View {
        List {
            appearanceSection
            navigationSection
            storageSection
            autoLockSection
            aiSection
            hiddenVaultSection
            privacySection
            localArchiveSection
            Group {
                CloudSyncSection()
                backupSection
            }
            aboutSection
            platformsSection
            helpSection
            legalSection
        }
        .navigationTitle("Security")
        .task { await loadStorage() }
        .alert("Export Passphrase", isPresented: $showExportPassphrase) {
            SecureField("Passphrase (min 8)", text: $exportPassphrase)
            Button("Cancel", role: .cancel) { exportPassphrase = "" }
            Button("Export") { runExport() }
        } message: {
            Text("You’ll need this passphrase to restore the archive. It isn’t stored anywhere.")
        }
        .sheet(item: $exportedArchive) { item in ExportShareSheet(url: item.url) }
        .fileImporter(isPresented: $showImportPicker, allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { handleImportPick($0) }
        .alert("Archive Passphrase", isPresented: $showImportPassphrase) {
            SecureField("Passphrase", text: $importPassphrase)
            Button("Cancel", role: .cancel) { pendingImportURL = nil; importPassphrase = "" }
            Button("Restore") { runImport() }
        } message: {
            Text("Enter the passphrase this .fwvault was exported with.")
        }
    }

    // MARK: Appearance

    private var aiSection: some View {
        Section {
            Toggle("Let Ask AI see my files", isOn: $aiAllowAll)
        } header: {
            Text("Ask AI")
        } footer: {
            Text("When on, Gemini can read your visible files when you ask a question, without asking each time. Hidden files always ask first.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: $appearanceRaw) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: Navigation (iPad / Mac only — the big canvas)

    @ViewBuilder
    private var navigationSection: some View {
        #if os(iOS)
        if horizontalSizeClass == .regular {
            navigationPicker
        }
        #else
        navigationPicker
        #endif
    }

    private var navigationPicker: some View {
        Section {
            Picker("Section switcher", selection: $navRaw) {
                ForEach(NavStyle.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
            }
            .pickerStyle(.inline)
        } header: {
            Text("Navigation")
        } footer: {
            Text("Show the Vault / Hidden / Security switcher in a left sidebar (with your folders under it) or as a centered bar across the top.")
        }
    }

    // MARK: Storage

    private var storageSection: some View {
        Section("Storage") {
            if let storage, storage.totalBytes > 0 {
                Chart(categoryRows(storage)) { row in
                    BarMark(x: .value("Bytes", row.bytes), y: .value("Category", row.name))
                        .foregroundStyle(by: .value("Category", row.name))
                }
                .chartLegend(.hidden)
                .frame(height: 160)
                LabeledContent("Total", value: ByteCountFormatter.string(fromByteCount: storage.totalBytes, countStyle: .file))
                LabeledContent("Items", value: "\(storage.itemCount)")
            } else {
                Text("Your vault is empty.").foregroundStyle(.secondary)
            }
        }
    }

    private struct CategoryRow: Identifiable {
        let id = UUID(); let name: String; let bytes: Int64
    }
    private func categoryRows(_ s: StorageBreakdown) -> [CategoryRow] {
        s.bytesByCategory.map { CategoryRow(name: $0.key.rawValue.capitalized, bytes: $0.value) }
            .sorted { $0.bytes > $1.bytes }
    }

    // MARK: Auto-lock

    private var autoLockSection: some View {
        Section {
            Picker("Lock after", selection: $autoLockSeconds) {
                ForEach(AutoLock.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .onChange(of: autoLockSeconds) { _ in app.scheduleAutoLock() }
        } header: {
            Text("Inactivity Auto-Lock")
        } footer: {
            Text("Locks the hidden vault after this idle time. The vault also always locks when the app goes to the background.")
        }
    }

    // MARK: Hidden vault

    private var hiddenVaultSection: some View {
        Section {
            Button(role: .destructive) { app.lockHidden() } label: {
                Label("Lock Hidden Vault Now", systemImage: "lock.fill")
            }
            .disabled(!app.hiddenUnlocked)

            Toggle("Require biometrics only", isOn: Binding(
                get: { app.biometricsOnly }, set: { app.biometricsOnly = $0 }))
                .disabled(!BiometricAuth.biometricsAvailable && !app.biometricsOnly)
            if !BiometricAuth.biometricsAvailable {
                Text("Face ID or Touch ID is not currently available. The device passcode remains the unlock method.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Hidden Vault")
        } footer: {
            Text("With this off, Face ID or Touch ID falls back to your device passcode. With it on, only biometrics can unlock the hidden vault.")
        }
    }

    // MARK: Privacy toggles

    private var privacySection: some View {
        Section {
            Toggle("Allow Screenshots", isOn: $allowScreenshots)
            Toggle("Sync to Apple Watch", isOn: $watchSync)
            Toggle("Document Previews", isOn: $documentPreviews)
        } header: {
            Text("Privacy")
        } footer: {
            Text("Screenshots off keeps vault content out of the app-switcher preview and screen recordings. Apple Watch sync mirrors only non-hidden files to the watch. Document Previews render a PDF’s first page on its tile.")
        }
    }

    // MARK: Local encrypted archive

    private var localArchiveSection: some View {
        Section {
            Button { showExportPassphrase = true } label: {
                Label("Export .fwvault", systemImage: "square.and.arrow.up")
            }
            Button { showImportPicker = true } label: {
                Label("Restore from .fwvault", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("Encrypted Archive")
        } footer: {
            Text("Export the whole vault as a single passphrase-protected .fwvault file (Save to Files), or restore one. Same format as the FileWall Android app.")
        }
    }

    // MARK: Cloud backup

    private var backupSection: some View {
        Section {
            if auth.isSignedIn {
                LabeledContent("Signed in", value: auth.email ?? "Google")
                Button {
                    run { let r = try await DriveBackupService.shared.backup(sides: [.standard, .hidden])
                          return "Backed up \(r.items) file\(r.items == 1 ? "" : "s")." }
                } label: { Label("Back Up Now", systemImage: "icloud.and.arrow.up") }
                Button {
                    run { let r = try await DriveBackupService.shared.restore()
                          return "Restored \(r.items) file\(r.items == 1 ? "" : "s")." }
                } label: { Label("Restore from Backup", systemImage: "icloud.and.arrow.down") }
                Toggle("Back up daily", isOn: $dailyBackup)
                    .onChange(of: dailyBackup) { on in
                        if on { BackgroundBackup.schedule() } else { BackgroundBackup.cancel() }
                    }
                Button(role: .destructive) { auth.signOut() } label: {
                    Label("Sign Out", systemImage: "person.crop.circle.badge.xmark")
                }
            } else {
                Button {
                    run { try await auth.signIn(); return "Signed in." }
                } label: { Label("Sign in with Google", systemImage: "person.crop.circle.badge.plus") }
            }
            if working { ProgressView() }
            if let backupStatus { Text(backupStatus).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Cloud Backup & Sync")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Encrypted before it leaves your device and shares one backup with the FileWall Android app. As safe as your Google account.")
                if !auth.isSignedIn {
                    Text("By signing in, you agree to our terms.")
                    HStack(spacing: 6) {
                        Link("Terms of Use", destination: FileWallLink.terms)
                        Text("·").foregroundStyle(.secondary)
                        Link("Privacy Policy", destination: FileWallLink.privacy)
                    }
                    .font(.footnote)
                }
            }
        }
    }

    // MARK: About / links

    private var aboutSection: some View {
        Section {
            Link(destination: FileWallLink.home) { Label("FileWall Website", systemImage: "safari") }
            Link(destination: FileWallLink.screens) { Label("Screenshots", systemImage: "photo.on.rectangle") }
            Link(destination: FileWallLink.news) { Label("What’s New", systemImage: "newspaper") }
            Link(destination: FileWallLink.appleBeta) { Label("Apple Beta Program", systemImage: "hammer") }
            Link(destination: FileWallLink.download) { Label("Get FileWall", systemImage: "arrow.down.app") }
        } header: {
            Text("About")
        }
    }

    private var platformsSection: some View {
        Section {
            Link(destination: FileWallLink.platforms) { Label("Overview", systemImage: "square.stack.3d.up") }
            Link(destination: FileWallLink.iPhone) { Label("iPhone", systemImage: "iphone") }
            Link(destination: FileWallLink.iPad) { Label("iPad", systemImage: "ipad") }
            Link(destination: FileWallLink.vision) { Label("Apple Vision Pro", systemImage: "eyeglasses") }
            Link(destination: FileWallLink.xr) { Label("Extended Reality", systemImage: "cube.transparent") }
        } header: {
            Text("Platforms")
        }
    }

    private var helpSection: some View {
        Section {
            Link(destination: FileWallLink.support) { Label("Support", systemImage: "questionmark.circle") }
            Link(destination: FileWallLink.accessibility) { Label("Accessibility", systemImage: "accessibility") }
        } header: {
            Text("Help")
        }
    }

    private var legalSection: some View {
        Section {
            Link(destination: FileWallLink.privacy) { Label("Privacy Policy", systemImage: "hand.raised") }
            Link(destination: FileWallLink.terms) { Label("Terms of Use", systemImage: "doc.plaintext") }
            Link(destination: FileWallLink.trademarks) { Label("Trademarks", systemImage: "checkmark.seal") }
        } header: {
            Text("Legal")
        } footer: {
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Text("FileWall \(version)")
            }
        }
    }

    // MARK: Actions

    private func loadStorage() async {
        storage = try? await VaultService.shared.vaultStore().storageBreakdown(side: .standard)
    }

    private func run(_ op: @escaping () async throws -> String) {
        working = true; backupStatus = nil
        Task {
            do { backupStatus = try await op() } catch { backupStatus = error.localizedDescription }
            await loadStorage(); working = false
        }
    }

    private func runExport() {
        let pass = exportPassphrase; exportPassphrase = ""
        working = true; backupStatus = nil
        Task {
            do { exportedArchive = IdentifiableURL(url: try await DriveBackupService.shared.exportLocalArchive(passphrase: pass)) }
            catch { backupStatus = error.localizedDescription }
            working = false
        }
    }

    private func handleImportPick(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result, let picked = urls.first else { return }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(picked.lastPathComponent)
        try? FileManager.default.removeItem(at: temp)
        do {
            try FileManager.default.copyItem(at: picked, to: temp)
            pendingImportURL = temp
            showImportPassphrase = true
        } catch {
            backupStatus = "Couldn’t read that file."
        }
    }

    private func runImport() {
        guard let url = pendingImportURL else { return }
        let pass = importPassphrase
        importPassphrase = ""; pendingImportURL = nil
        working = true; backupStatus = nil
        Task {
            do { let r = try await DriveBackupService.shared.importLocalArchive(from: url, passphrase: pass)
                 backupStatus = "Restored \(r.items) file\(r.items == 1 ? "" : "s")." }
            catch { backupStatus = error.localizedDescription }
            await loadStorage(); working = false
        }
    }
}

/// Wraps a URL so it can drive a `.sheet(item:)`.
private struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

/// A small sheet offering to save/share a freshly-exported archive.
private struct ExportShareSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "lock.doc").font(.system(size: 48)).foregroundStyle(.secondary)
                Text("Your encrypted archive is ready.").font(.headline)
                Text(url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                ShareLink(item: url) { Label("Save or Share", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent)
            }
            .padding()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}
