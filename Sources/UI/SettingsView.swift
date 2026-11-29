import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("filewall.theme") private var theme = "system"
    @AppStorage("filewall.gridView") private var gridView = true
    @AppStorage("filewall.sortField") private var sortField = VaultSort.date.rawValue
    @AppStorage("filewall.sortAscending") private var sortAscending = false
    @AppStorage("filewall.showDocPreviews") private var showDocPreviews = true

    var body: some View {
        NavigationStack {
            Form {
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
                Section {
                    Text("Appearance and view preferences sync with your FileWall account when Firebase Cloud Sync is connected. Security settings remain device-specific.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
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