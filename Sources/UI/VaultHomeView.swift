import SwiftUI
import UniformTypeIdentifiers

struct VaultHomeView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.scenePhase) private var scenePhase
    @State private var hiddenSecurity = HiddenVaultSecurity()
    @State private var showingHiddenGate = false
    @State private var section: VaultSection = .unlocked
    @AppStorage("filewall.sortField") private var sortRaw = VaultSort.date.rawValue
    @AppStorage("filewall.sortAscending") private var ascending = false
    @AppStorage("filewall.gridView") private var grid = true
    @State private var search = ""
    @State private var showingImporter = false
    @State private var showingFolder = false
    @State private var showingBackup = false
    @State private var showingConvert = false
    @State private var showingSettings = false
    @State private var selectedItem: VaultItem?
    @State private var folderName = ""
    @State private var selectedFolderID: String?
    @State private var folderToRename: VaultFolder?
    @State private var showingRenameFolder = false
    @State private var folderToDelete: VaultFolder?
    @State private var showingDeleteFolder = false
    @State private var selectionMode = false
    @State private var selectedItemIDs: Set<String> = []
    @State private var pendingDeepLink: URL?
    @State private var cloudSync = FirebaseCloudSync()
    @State private var cloudSyncTask: Task<Void, Never>?
    @State private var isCloudSyncing = false

    private var cloudSyncFingerprint: String {
        (vault.items.map { "file:\($0.id):\($0.modifiedAt)" } +
         vault.folders.map { "folder:\($0.id):\($0.modifiedAt)" })
            .sorted().joined(separator: "|")
    }

    private var sourceItems: [VaultItem] {
        let source: [VaultItem]
        switch section {
        case .unlocked: source = vault.visibleItems
        case .hidden: source = hiddenSecurity.isUnlocked ? vault.hiddenItems : []
        case .archived: source = vault.archivedItems
        case .deleted: source = vault.deletedItems
        }
        let inFolder: [VaultItem]
        if let selectedFolderID, let folder = vault.folders.first(where: { $0.id == selectedFolderID }) {
            if folder.hidden {
                guard hiddenSecurity.isUnlocked else { return [] }
                inFolder = vault.items.filter { $0.folderId == selectedFolderID && !$0.archived && $0.deletedAt == 0 }
            } else {
                inFolder = source.filter { $0.folderId == selectedFolderID }
            }
        } else {
            inFolder = source
        }
        let filtered = inFolder.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return filtered.sorted {
            let comparison: ComparisonResult
            switch VaultSort(rawValue: sortRaw) ?? .date {
            case .date: comparison = $0.addedAt == $1.addedAt ? .orderedSame : ($0.addedAt < $1.addedAt ? .orderedAscending : .orderedDescending)
            case .name: comparison = $0.name.localizedStandardCompare($1.name)
            case .size: comparison = $0.sizeBytes == $1.sizeBytes ? .orderedSame : ($0.sizeBytes < $1.sizeBytes ? .orderedAscending : .orderedDescending)
            case .type: comparison = $0.category.localizedStandardCompare($1.category)
            }
            if comparison == .orderedSame { return $0.id < $1.id }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    var body: some View {
        NavigationSplitView {
            List {
                Section("Vault") {
                    ForEach(VaultSection.allCases) { value in
                        Button {
                            selectedFolderID = nil
                            section = value
                            if value == .hidden && !hiddenSecurity.isUnlocked { showingHiddenGate = true }
                        } label: {
                            Label(value.rawValue, systemImage: icon(for: value))
                                .foregroundStyle(section == value && selectedFolderID == nil ? Color.accentColor : Color.primary)
                        }
                        .listRowBackground(section == value && selectedFolderID == nil ? Color.accentColor.opacity(0.10) : Color.clear)
                    }
                }
                Section("Folders") {
                    ForEach(vault.folders.filter { !$0.isDeleted && (!$0.hidden || hiddenSecurity.isUnlocked) }) { folder in
                        Button {
                            selectedFolderID = folder.id
                            section = .unlocked
                        } label: {
                            Label(folder.name, systemImage: "folder.fill").foregroundStyle(folderColor(folder.colorIndex))
                                .foregroundStyle(selectedFolderID == folder.id ? Color.accentColor : Color.primary)
                        }
                        .listRowBackground(selectedFolderID == folder.id ? Color.accentColor.opacity(0.10) : Color.clear)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") {
                                folderToRename = folder
                                folderName = folder.name
                                showingRenameFolder = true
                            }
                            Menu("Folder Color") {
                                ForEach(0..<8, id: \.self) { color in
                                    Button("Color \(color + 1)") { perform { try vault.setFolderColor(folder, colorIndex: color) } }
                                }
                            }
                            Button(folder.hidden ? "Unhide Folder" : "Hide Folder", systemImage: "eye.slash") {
                                perform { try vault.setFolderHidden(folder, hidden: !folder.hidden) }
                                if folder.hidden && selectedFolderID == folder.id { selectedFolderID = nil }
                            }
                            Button("Delete Folder", systemImage: "trash", role: .destructive) {
                                folderToDelete = folder
                                showingDeleteFolder = true
                            }
                        }
                    }
                }
            }
            .navigationTitle("FileWall")
        } detail: {
            VStack(spacing: 12) {
                Picker("Vault", selection: $section) {
                    ForEach(VaultSection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                HStack {
                    Picker("Sort", selection: Binding(
                        get: { sortRaw },
                        set: { sortRaw = $0; settingsTouched() }
                    )) {
                        ForEach(VaultSort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                    Button { ascending.toggle(); settingsTouched() } label: {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                    }
                    .accessibilityLabel(ascending ? "Ascending order" : "Descending order")
                    Button { grid.toggle(); settingsTouched() } label: {
                        Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(grid ? "Switch to list view" : "Switch to grid view")
                }
                .padding(.horizontal)
                if grid {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 14) {
                            ForEach(sourceItems) { item in itemCard(item).hoverEffect().draggable(item.name) }
                        }.padding()
                    }
                } else {
                    List(sourceItems) { item in itemRow(item) }
                }
                Spacer(minLength: 0)
            }
            .navigationTitle(selectedFolderID.flatMap { id in vault.folders.first(where: { $0.id == id })?.name } ?? section.rawValue)
            .searchable(text: $search, prompt: "Search files")
            .onChange(of: section) { _, value in
                if value != .unlocked { selectedFolderID = nil }
                selectedItemIDs.removeAll()
                selectionMode = false
                if value == .hidden && !hiddenSecurity.isUnlocked { showingHiddenGate = true }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() { try vault.importFile(url) }
                } catch { vault.report(error) }
            }
            .alert("Create folder", isPresented: $showingFolder) {
                TextField("Folder name", text: $folderName)
                Button("Cancel", role: .cancel) { folderName = "" }
                Button("Create") {
                    do { try vault.createFolder(name: folderName); folderName = "" }
                    catch { vault.report(error) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selectionMode ? "Done" : "Select") {
                        selectionMode.toggle()
                        if !selectionMode { selectedItemIDs.removeAll() }
                    }
                    .disabled(sourceItems.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if !selectedItemIDs.isEmpty {
                            Menu("Selected (\(selectedItemIDs.count))") {
                                if section == .deleted {
                                    Button("Restore Selected", systemImage: "arrow.uturn.backward") {
                                        performSelected { try vault.restore($0) }
                                    }
                                    Button("Delete Selected Permanently", systemImage: "trash", role: .destructive) {
                                        performSelected { try vault.deletePermanently($0) }
                                    }
                                } else {
                                    let selectedItems = sourceItems.filter { selectedItemIDs.contains($0.id) }
                                    let allHidden = selectedItems.allSatisfy(\.hidden)
                                    let allArchived = selectedItems.allSatisfy(\.archived)
                                    Button(allHidden ? "Unhide Selected" : "Hide Selected", systemImage: "eye.slash") {
                                        performSelected { try vault.setHidden($0, hidden: !allHidden) }
                                    }
                                    Button(allArchived ? "Unarchive Selected" : "Archive Selected", systemImage: "archivebox") {
                                        performSelected { try vault.setArchived($0, archived: !allArchived) }
                                    }
                                    Button("Move Selected to Recently Deleted", systemImage: "trash", role: .destructive) {
                                        performSelected { try vault.moveToTrash($0) }
                                    }
                                    Menu("Move Selected to Folder") {
                                        Button("Root", systemImage: "tray") {
                                            performSelected { try vault.moveItem($0, to: nil) }
                                        }
                                        ForEach(vault.folders.filter { !$0.isDeleted && (!$0.hidden || hiddenSecurity.isUnlocked) }) { folder in
                                            Button(folder.name, systemImage: "folder") {
                                                performSelected { try vault.moveItem($0, to: folder.id) }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Button("New Folder", systemImage: "folder.badge.plus") { showingFolder = true }
                        Button("Import Files", systemImage: "square.and.arrow.down") { showingImporter = true }
                        Button("Backup & Restore", systemImage: "externaldrive.badge.timemachine") { showingBackup = true }
                        Button("Convert", systemImage: "doc.badge.gearshape") { showingConvert = true }
                        Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    } label: { Image(systemName: "plus") }
                }
            }
        }
        .sheet(isPresented: $showingBackup) { PortableBackupSheet().environment(vault) }
        .sheet(isPresented: $showingConvert) { ConvertView().environment(vault) }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .confirmationDialog("Delete folder and its live files?", isPresented: $showingDeleteFolder, presenting: folderToDelete) { folder in
            Button("Delete Folder", role: .destructive) {
                perform { try vault.deleteFolder(folder) }
                if selectedFolderID == folder.id { selectedFolderID = nil }
                folderToDelete = nil
            }
            Button("Cancel", role: .cancel) { folderToDelete = nil }
        } message: { _ in
            Text("Live files in this folder will be permanently deleted. Archived and Recently Deleted files will be kept and moved to the root.")
        }
        .sheet(item: $selectedItem) { item in FilePreviewSheet(item: item).environment(vault) }
        .alert("Rename folder", isPresented: $showingRenameFolder) {
            TextField("Folder name", text: $folderName)
            Button("Cancel", role: .cancel) { folderToRename = nil }
            Button("Save") {
                if let folderToRename { perform { try vault.renameFolder(folderToRename, to: folderName) } }
                folderToRename = nil
            }
        }
        .sheet(isPresented: $showingHiddenGate, onDismiss: {
            if !hiddenSecurity.isUnlocked { section = .unlocked }
            if let pendingDeepLink {
                self.pendingDeepLink = nil
                handleDeepLink(pendingDeepLink)
            }
        }) { HiddenVaultGateView(security: hiddenSecurity) }
        .onChange(of: cloudSyncFingerprint) { _, _ in
            scheduleCloudSync()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                hiddenSecurity.lock()
                try? vault.clearPreviewCache()
                if section == .hidden { section = .unlocked }
            }
        }
        .alert("FileWall", isPresented: Binding(
            get: { vault.lastError != nil },
            set: { if !$0 { vault.clearError() } }
        )) {
            Button("OK") { vault.clearError() }
        } message: { Text(vault.lastError ?? "") }
        .onOpenURL { url in
            guard url.scheme == "filewall" else { return }
            // Defer sheet-producing routes while the hidden-vault gate is on screen.
            // SwiftUI cannot reliably present a second sheet over an active lock gate.
            if showingHiddenGate {
                pendingDeepLink = url
            } else {
                handleDeepLink(url)
            }
        }
    }



    /// Keep the iOS vault in step after imports, renames, moves, archive and
    /// trash operations. Android already debounces local changes into sync;
    /// this gives iOS the same behaviour without requiring the user to reopen
    /// the backup sheet and press "Sync now" after every file operation.
    private func scheduleCloudSync() {
        guard !isCloudSyncing, cloudSync.isSignedIn else { return }
        cloudSyncTask?.cancel()
        cloudSyncTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, !isCloudSyncing, cloudSync.isSignedIn else { return }
            isCloudSyncing = true
            defer { isCloudSyncing = false }
            do {
                _ = try await cloudSync.syncNow(vault: vault)
            } catch {
                vault.report(error)
            }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "filewall" else { return }
        switch url.host {
        case "search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "query" })?.value ?? ""
            section = .unlocked
            selectedFolderID = nil
            search = query
        case "convert": showingConvert = true
        case "settings": showingSettings = true
        default: break
        }
    }

    @ViewBuilder private func itemCard(_ item: VaultItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VaultThumbnailView(item: item)
                .frame(maxWidth: .infinity, minHeight: 95, maxHeight: 95)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(item.name).font(.headline).lineLimit(2)
            Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                .font(.caption).foregroundStyle(.secondary)
            if !selectionMode { itemMenu(item) }
        }
        .padding(10).background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if selectionMode && selectedItemIDs.contains(item.id) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2).foregroundStyle(.tint).padding(8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selectionMode { toggleSelection(item) } else { selectedItem = item }
        }
    }

    private func itemRow(_ item: VaultItem) -> some View {
        HStack {
            Image(systemName: symbol(for: item)).font(.title2).frame(width: 38)
            VStack(alignment: .leading) {
                Text(item.name).lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selectionMode {
                Image(systemName: selectedItemIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedItemIDs.contains(item.id) ? Color.accentColor : Color.secondary)
            } else {
                itemMenu(item)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selectionMode { toggleSelection(item) } else { selectedItem = item }
        }
    }

    private func toggleSelection(_ item: VaultItem) {
        if selectedItemIDs.contains(item.id) { selectedItemIDs.remove(item.id) }
        else { selectedItemIDs.insert(item.id) }
    }

    private func performSelected(_ action: (VaultItem) throws -> Void) {
        let selected = sourceItems.filter { selectedItemIDs.contains($0.id) }
        do {
            for item in selected { try action(item) }
            selectedItemIDs.removeAll()
            selectionMode = false
        } catch { vault.report(error) }
    }

    @ViewBuilder private func itemMenu(_ item: VaultItem) -> some View {
        Menu {
            if section == .deleted {
                Button("Restore", systemImage: "arrow.uturn.backward") { perform { try vault.restore(item) } }
                Button("Delete Permanently", systemImage: "trash", role: .destructive) { perform { try vault.deletePermanently(item) } }
            } else {
                Button(item.hidden ? "Unhide" : "Hide", systemImage: "eye.slash") { perform { try vault.setHidden(item, hidden: !item.hidden) } }
                Menu("Move to Folder") {
                    Button("Root", systemImage: "tray") { perform { try vault.moveItem(item, to: nil) } }
                    ForEach(vault.folders.filter { !$0.isDeleted && (!$0.hidden || hiddenSecurity.isUnlocked) }) { folder in
                        Button(folder.name, systemImage: "folder") { perform { try vault.moveItem(item, to: folder.id) } }
                    }
                }
                Button(item.archived ? "Unarchive" : "Archive", systemImage: "archivebox") { perform { try vault.setArchived(item, archived: !item.archived) } }
                Button("Move to Recently Deleted", systemImage: "trash", role: .destructive) { perform { try vault.moveToTrash(item) } }
            }
        } label: { Image(systemName: "ellipsis").padding(8) }
    }

    private func folderColor(_ index: Int) -> Color {
        let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .red, .teal, .gray]
        return colors[max(0, min(index, colors.count - 1))]
    }

    private func settingsTouched() {
        UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "filewall.settings.updatedAt")
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { vault.report(error) }
    }

    private func icon(for section: VaultSection) -> String {
        switch section { case .unlocked: "lock.open"; case .hidden: "eye.slash"; case .archived: "archivebox"; case .deleted: "trash" }
    }
    private func symbol(for item: VaultItem) -> String {
        switch item.category { case "Images": "photo"; case "Videos": "video"; case "Audio": "waveform"; case "PDFs": "doc.richtext"; default: "doc" }
    }
}