import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("filewall.theme") private var theme = "system"
    @AppStorage("filewall.gridView") private var gridView = true
    @AppStorage("filewall.sortField") private var sortField = VaultSort.date.rawValue
    @AppStorage("filewall.sortAscending") private var sortAscending = false
    @AppStorage("filewall.showDocPreviews") private var showDocPreviews = true
    @State private var geminiAPIKey = ""
    @State private var geminiKeyStatus = ""
    @AppStorage("filewall.aiConsent") private var aiConsent = false

    var body: some View {
        NavigationStack {
            Form {
                AppleAccountSection()
                SecurityAndStorageSection()
                AskFilesSection()
                Section("Appearance") {
                    Picker("Theme", selection: settingBinding($theme)) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                }
                Section("Vault view") {
                    Toggle("Grid layout", isOn: settingBinding($gridView))
                    Picker("Default sort", selection: settingBinding($sortField)) {
                        ForEach(VaultSort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Toggle("Ascending order", isOn: settingBinding($sortAscending))
                    Toggle("Document previews", isOn: settingBinding($showDocPreviews))
                }
                Section("AI document suggestions") {
                    Toggle("Allow Gemini for future documents", isOn: $aiConsent)
                    SecureField("Gemini API key", text: $geminiAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save Gemini API key") {
                        do {
                            try GeminiAPIKeyStore.save(geminiAPIKey)
                            geminiAPIKey = ""
                            geminiKeyStatus = "API key saved securely in this device's Keychain."
                        } catch { geminiKeyStatus = error.localizedDescription }
                    }
                    .disabled(geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if GeminiAPIKeyStore.load() != nil {
                        Button("Remove Gemini API key", role: .destructive) {
                            GeminiAPIKeyStore.delete()
                            geminiAPIKey = ""
                            geminiKeyStatus = "API key removed."
                        }
                    }
                    if !geminiKeyStatus.isEmpty { Text(geminiKeyStatus).font(.footnote).foregroundStyle(.secondary) }
                    Text("FileWall sends document text to Google Gemini only after you request suggestions and confirm. Your API key stays in this device's Keychain.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Text("Appearance and view preferences sync with your FileWall account when Firebase Cloud Sync is connected. Security settings remain device-specific.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onAppear { if GeminiAPIKeyStore.load() != nil { geminiKeyStatus = "Gemini API key is configured on this device." } }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private func settingBinding<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(
            get: { binding.wrappedValue },
            set: {
                binding.wrappedValue = $0
                UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "filewall.settings.updatedAt")
            }
        )
    }
}
/// Placeholders: both need a paid Apple Developer capability.
private struct AppleAccountSection: View {
    var body: some View {
        Section("Apple (not active yet)") {
            Button("Sign in with Apple and Hide My Email", systemImage: "apple.logo") {}
            Button("Apple Pay", systemImage: "creditcard") {}
        }
    }
}
