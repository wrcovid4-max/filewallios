import SwiftUI
import UniformTypeIdentifiers

struct VaultHomeView: View {
    @Environment(VaultStore.self) private var vault
    @State private var section: VaultSection = .unlocked
    @State private var sort: VaultSort = .date
    @State private var ascending = false
    @State private var grid = true
    @State private var search = ""
    @State private var showingImporter = false
    @State private var showingFolder = false
    @State private var folderName = ""

    private var sourceItems: [VaultItem] {
        let source: [VaultItem]
        switch section {
        case .unlocked: source = vault.visibleItems
        case .hidden: source = vault.hiddenItems
        case .archived: source = vault.archivedItems
        case .deleted: source = vault.deletedItems
        }
        let filtered = source.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return filtered.sorted {
            let result: Bool
            switch sort {
            case .date: result = $0.addedAt < $1.addedAt
            case .name: result = $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .size: result = $0.sizeBytes < $1.sizeBytes
            case .type: result = $0.category < $1.category
            }
            return ascending ? result : !result
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(VaultSection.allCases) { value in
                    Label(value.rawValue, systemImage: icon(for: value)).tag(value)
                }
            }
            .navigationTitle("FileWall")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingImporter = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Import files")
                }
            }
        } detail: {
            VStack(spacing: 12) {
                Picker("Vault", selection: $section) {
                    ForEach(VaultSection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                HStack {
                    Picker("Sort", selection: $sort) {
                        ForEach(VaultSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Button { ascending.toggle() } label: {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                    }
                    Button { grid.toggle() } label: {
                        Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
                    }
                }
                .padding(.horizontal)
                if grid {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 14) {
                            ForEach(sourceItems) { item in itemCard(item) }
                        }.padding()
                    }
                } else {
                    List(sourceItems) { item in itemRow(item) }
                }
                Spacer(minLength: 0)
            }
            .navigationTitle(section.rawValue)
            .searchable(text: $search, prompt: "Search files")
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() { try vault.importFile(url) }
                } catch { vaultError(error) }
            }
            .alert("Create folder", isPresented: $showingFolder) {
                TextField("Folder name", text: $folderName)
                Button("Cancel", role: .cancel) { folderName = "" }
                Button("Create") {
                    do { try vault.createFolder(name: folderName); folderName = "" }
                    catch { vaultError(error) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New Folder", systemImage: "folder.badge.plus") { showingFolder = true }
                        Button("Import Files", systemImage: "square.and.arrow.down") { showingImporter = true }
                    } label: { Image(systemName: "plus") }
                }
            }
        }
        .alert("FileWall", isPresented: Binding(get: { vault.lastError != nil }, set: { if !$0 { } })) {
            Button("OK") {}
        } message: { Text(vault.lastError ?? "") }
    }

    @ViewBuilder private func itemCard(_ item: VaultItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol(for: item)).font(.system(size: 34)).frame(maxWidth: .infinity, minHeight: 95)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            Text(item.name).font(.headline).lineLimit(2)
            Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                .font(.caption).foregroundStyle(.secondary)
            itemMenu(item)
        }
        .padding(10).background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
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
            itemMenu(item)
        }
    }

    @ViewBuilder private func itemMenu(_ item: VaultItem) -> some View {
        Menu {
            if section == .deleted {
                Button("Restore", systemImage: "arrow.uturn.backward") { try? vault.restore(item) }
                Button("Delete Permanently", systemImage: "trash", role: .destructive) { try? vault.deletePermanently(item) }
            } else {
                Button(item.hidden ? "Unhide" : "Hide", systemImage: "eye.slash") { try? vault.setHidden(item, hidden: !item.hidden) }
                Button(item.archived ? "Unarchive" : "Archive", systemImage: "archivebox") { try? vault.setArchived(item, archived: !item.archived) }
                Button("Move to Recently Deleted", systemImage: "trash", role: .destructive) { try? vault.moveToTrash(item) }
            }
        } label: { Image(systemName: "ellipsis").padding(8) }
    }

    private func icon(for section: VaultSection) -> String {
        switch section { case .unlocked: "lock.open"; case .hidden: "eye.slash"; case .archived: "archivebox"; case .deleted: "trash" }
    }
    private func symbol(for item: VaultItem) -> String {
        switch item.category { case "Images": "photo"; case "Videos": "video"; case "Audio": "waveform"; case "PDFs": "doc.richtext"; default: "doc" }
    }
    private func vaultError(_ error: Error) { /* surfaced by the store's error state in the next UI pass */ }
}