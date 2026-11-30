import Foundation
import Observation
import UniformTypeIdentifiers
import CryptoKit

@MainActor
@Observable
final class VaultStore {
    private(set) var items: [VaultItem] = []
    private(set) var folders: [VaultFolder] = []
    private(set) var fileTombstones: [VaultItem] = []
    private(set) var isUnlocked = true
    private(set) var lastError: String?
    private let root: URL
    private let previewRoot: URL
    private var key: SymmetricKey?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("FileWall", isDirectory: true)
        previewRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("FileWallPreview", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("blobs"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: previewRoot, withIntermediateDirectories: true)
            try clearPreviewCache()
            key = try KeychainKey.loadOrCreate()
            purgeLegacyPlaintextAISuggestionCache()
            try loadMetadata()
            try purgeExpiredTrash()
        } catch { lastError = error.localizedDescription }
    }

    var visibleItems: [VaultItem] { items.filter { !$0.hidden && !$0.archived && $0.deletedAt == 0 } }
    var hiddenItems: [VaultItem] { items.filter { $0.hidden && !$0.archived && $0.deletedAt == 0 } }
    var archivedItems: [VaultItem] { items.filter { $0.archived && $0.deletedAt == 0 } }
    var deletedItems: [VaultItem] { items.filter { $0.deletedAt > 0 } }

    func report(_ error: Error) { lastError = error.localizedDescription }
    func upsertFolder(_ folder: VaultFolder) {
        if folder.isDeleted {
            let liveItems = items.filter { $0.folderId == folder.id && $0.deletedAt == 0 && !$0.archived }
            for item in liveItems {
                recordFileTombstone(item)
                try? FileManager.default.removeItem(at: root.appendingPathComponent("blobs").appendingPathComponent(item.blobName))
                removeThumbnailCache(for: item)
                clearAISuggestionCache(for: item)
            }
            let liveIDs = Set(liveItems.map(\.id))
            items.removeAll { liveIDs.contains($0.id) }
            for index in items.indices where items[index].folderId == folder.id {
                items[index].folderId = nil
                items[index].updatedAt = nowMillis
            }
        }
        if let index = folders.firstIndex(where: { $0.id == folder.id }) { folders[index] = folder }
        else { folders.append(folder) }
        do { try saveMetadata() } catch { report(error) }
    }

    private func recordFileTombstone(_ item: VaultItem) {
        var tombstone = item
        tombstone.deletedAt = nowMillis
        tombstone.updatedAt = nowMillis
        fileTombstones.removeAll { $0.id == item.id }
        fileTombstones.append(tombstone)
    }

    func importPlaintext(_ manifestItem: VaultManifest.ManifestItem, from source: URL) throws {
        guard let key else { throw VaultCipherError.invalidFormat }
        let id = UUID().uuidString.lowercased()
        let blobName = id + ".fw"
        let blob = root.appendingPathComponent("blobs").appendingPathComponent(blobName)
        try ChunkedVaultCipher.encrypt(source: source, destination: blob, key: key)
        let item = VaultItem(id: id, name: manifestItem.name, mimeType: manifestItem.mimeType,
            sizeBytes: manifestItem.sizeBytes, addedAt: manifestItem.addedAt, folderId: manifestItem.folderId,
            hidden: manifestItem.hidden, archived: manifestItem.archived, deletedAt: manifestItem.deletedAt,
            blobName: blobName, updatedAt: nowMillis)
        items.append(item)
        do { try saveMetadata() } catch {
            try? FileManager.default.removeItem(at: blob)
            throw error
        }
    }


    private func purgeLegacyPlaintextAISuggestionCache() {
        let defaults = UserDefaults.standard
        for (cacheKey, value) in defaults.dictionaryRepresentation()
        where cacheKey.hasPrefix("filewall.ai.questions.") && value is [String] {
            defaults.removeObject(forKey: cacheKey)
        }
    }

    private func aiSuggestionCacheKey(for item: VaultItem) -> String {
        "filewall.ai.questions.\(item.id).\(item.modifiedAt)"
    }

    /// AI question suggestions are cached as AES-GCM ciphertext, never plaintext UserDefaults.
    func cachedAISuggestions(for item: VaultItem) -> [String]? {
        guard !item.hidden, let key,
              let encrypted = UserDefaults.standard.data(forKey: aiSuggestionCacheKey(for: item)),
              let box = try? AES.GCM.SealedBox(combined: encrypted),
              let clear = try? AES.GCM.open(box, using: key),
              let questions = try? JSONDecoder().decode([String].self, from: clear),
              questions.count == 3 else { return nil }
        return questions
    }

    func saveAISuggestions(_ questions: [String], for item: VaultItem) {
        guard !item.hidden, questions.count == 3, let key,
              let clear = try? JSONEncoder().encode(questions),
              let box = try? AES.GCM.seal(clear, using: key),
              let encrypted = box.combined else { return }
        UserDefaults.standard.set(encrypted, forKey: aiSuggestionCacheKey(for: item))
    }

    private func clearAISuggestionCache(for item: VaultItem) {
        let prefix = "filewall.ai.questions.\(item.id)."
        for cacheKey in UserDefaults.standard.dictionaryRepresentation().keys where cacheKey.hasPrefix(prefix) {
            UserDefaults.standard.removeObject(forKey: cacheKey)
        }
    }

    func clearError() { lastError = nil }

    func importFile(_ url: URL) throws {
        guard let key else { throw VaultCipherError.invalidFormat }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let id = UUID().uuidString.lowercased()
        let blob = root.appendingPathComponent("blobs").appendingPathComponent(id + ".fw")
        try ChunkedVaultCipher.encrypt(source: url, destination: blob, key: key)
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
            let item = VaultItem(
                id: id, name: url.lastPathComponent,
                mimeType: values.contentType?.preferredMIMEType ?? "application/octet-stream",
                sizeBytes: Int64(values.fileSize ?? 0), addedAt: Int64(Date().timeIntervalSince1970 * 1000),
                folderId: nil, hidden: false, archived: false, deletedAt: 0, blobName: id + ".fw", updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
            )
            items.append(item)
            try saveMetadata()
        } catch {
            try? FileManager.default.removeItem(at: blob)
            throw error
        }
    }

    func rename(_ item: VaultItem, to name: String) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        items[index].name = name
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func moveToTrash(_ item: VaultItem) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].archived = false
        items[index].deletedAt = nowMillis
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func restore(_ item: VaultItem) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].deletedAt = 0
        items[index].archived = false
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func setHidden(_ item: VaultItem, hidden: Bool) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].hidden = hidden
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func setArchived(_ item: VaultItem, archived: Bool) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].archived = archived
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func createFolder(name: String, hidden: Bool = false) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let folder = VaultFolder(id: UUID().uuidString.lowercased(), name: trimmed, colorIndex: 0,
                                 createdAt: nowMillis, hidden: hidden, deletedAt: 0, updatedAt: nowMillis)
        folders.append(folder)
        try saveMetadata()
    }

    func renameFolder(_ folder: VaultFolder, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = trimmed
        folders[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func setFolderHidden(_ folder: VaultFolder, hidden: Bool) throws {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].hidden = hidden
        folders[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func setFolderColor(_ folder: VaultFolder, colorIndex: Int) throws {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].colorIndex = max(0, min(colorIndex, 7))
        folders[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func deleteFolder(_ folder: VaultFolder) throws {
        let liveItems = items.filter {
            $0.folderId == folder.id && $0.deletedAt == 0 && !$0.archived
        }
        for item in liveItems {
            recordFileTombstone(item)
            try? FileManager.default.removeItem(at: root.appendingPathComponent("blobs").appendingPathComponent(item.blobName))
            removeThumbnailCache(for: item)
            clearAISuggestionCache(for: item)
        }
        let liveIDs = Set(liveItems.map(\.id))
        items.removeAll { liveIDs.contains($0.id) }
        for index in items.indices where items[index].folderId == folder.id {
            items[index].folderId = nil
            items[index].updatedAt = nowMillis
        }
        if let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index].deletedAt = nowMillis
            folders[index].updatedAt = nowMillis
        }
        try saveMetadata()
    }

    func moveItem(_ item: VaultItem, to folderID: String?) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].folderId = folderID
        items[index].updatedAt = nowMillis
        try saveMetadata()
    }

    func deletePermanently(_ item: VaultItem) throws {
        recordFileTombstone(item)
        items.removeAll { $0.id == item.id }
        try saveMetadata()
        try? FileManager.default.removeItem(at: root.appendingPathComponent("blobs").appendingPathComponent(item.blobName))
        removeThumbnailCache(for: item)
        clearAISuggestionCache(for: item)
    }

    func thumbnailCacheURL(for item: VaultItem) -> URL {
        let digest = SHA256.hash(data: Data(item.id.utf8))
            .prefix(12)
            .map { String(format: "%02x", $0) }
            .joined()
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FileWallThumbnails", isDirectory: true)
            .appendingPathComponent("\(digest)-\(item.modifiedAt).jpg")
    }

    func removeThumbnailCache(for item: VaultItem) {
        try? FileManager.default.removeItem(at: thumbnailCacheURL(for: item))
    }

    func clearFileTombstone(_ id: String) throws {
        fileTombstones.removeAll { $0.id == id }
        try saveMetadata()
    }

    func makePreview(_ item: VaultItem) throws -> URL {
        guard let key else { throw VaultCipherError.invalidFormat }
        try FileManager.default.createDirectory(at: previewRoot, withIntermediateDirectories: true)
        let ext = item.fileExtension.isEmpty ? "file" : item.fileExtension
        let destination = previewRoot.appendingPathComponent(UUID().uuidString + "." + ext)
        let source = root.appendingPathComponent("blobs").appendingPathComponent(item.blobName)
        do {
            try ChunkedVaultCipher.decrypt(source: source, destination: destination, key: key)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: destination.path)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func clearPreviewCache() throws {
        let files = try FileManager.default.contentsOfDirectory(at: previewRoot, includingPropertiesForKeys: nil)
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    func removePreview(_ url: URL) {
        guard url.deletingLastPathComponent() == previewRoot else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func exportDecrypted(_ item: VaultItem, to destination: URL) throws {
        guard let key else { throw VaultCipherError.invalidFormat }
        let source = root.appendingPathComponent("blobs").appendingPathComponent(item.blobName)
        try ChunkedVaultCipher.decrypt(source: source, destination: destination, key: key)
    }

    private func purgeExpiredTrash() throws {
        let cutoff = Int64(Date().addingTimeInterval(-30 * 24 * 60 * 60).timeIntervalSince1970 * 1000)
        let expired = items.filter { $0.deletedAt > 0 && $0.deletedAt < cutoff }
        guard !expired.isEmpty else { return }
        for item in expired {
            recordFileTombstone(item)
            try? FileManager.default.removeItem(at: root.appendingPathComponent("blobs").appendingPathComponent(item.blobName))
            removeThumbnailCache(for: item)
            clearAISuggestionCache(for: item)
        }
        let ids = Set(expired.map(\.id))
        items.removeAll { ids.contains($0.id) }
        try saveMetadata()
    }

    func upsertRemoteItem(_ item: VaultItem) throws {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        else { items.append(item) }
        try saveMetadata()
    }

    func hasBlob(for item: VaultItem) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("blobs").appendingPathComponent(item.blobName).path)
    }

    func plaintextData(for item: VaultItem) throws -> Data {
        guard let key else { throw VaultCipherError.invalidFormat }
        let temporary = previewRoot.appendingPathComponent(UUID().uuidString + ".plain")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = root.appendingPathComponent("blobs").appendingPathComponent(item.blobName)
        try ChunkedVaultCipher.decrypt(source: source, destination: temporary, key: key)
        return try Data(contentsOf: temporary)
    }

    func writeIncomingPlaintextFile(_ source: URL, for item: VaultItem) throws {
        guard let key else { throw VaultCipherError.invalidFormat }
        let blobName = item.id + ".fw"
        let destination = root.appendingPathComponent("blobs").appendingPathComponent(blobName)
        try ChunkedVaultCipher.encrypt(source: source, destination: destination, key: key)
        let stored = VaultItem(id: item.id, name: item.name, mimeType: item.mimeType,
            sizeBytes: item.sizeBytes, addedAt: item.addedAt, folderId: item.folderId,
            hidden: item.hidden, archived: item.archived, deletedAt: item.deletedAt,
            blobName: blobName, updatedAt: item.updatedAt)
        try upsertRemoteItem(stored)
    }

    func writeIncomingPlaintext(_ plaintext: Data, for item: VaultItem) throws {
        guard let key else { throw VaultCipherError.invalidFormat }
        let staging = previewRoot.appendingPathComponent(UUID().uuidString + ".incoming")
        defer { try? FileManager.default.removeItem(at: staging) }
        try plaintext.write(to: staging, options: [.atomic, .completeFileProtectionUnlessOpen])
        let blobName = item.id + ".fw"
        let destination = root.appendingPathComponent("blobs").appendingPathComponent(blobName)
        try ChunkedVaultCipher.encrypt(source: staging, destination: destination, key: key)
        let stored = VaultItem(id: item.id, name: item.name, mimeType: item.mimeType,
            sizeBytes: item.sizeBytes, addedAt: item.addedAt, folderId: item.folderId,
            hidden: item.hidden, archived: item.archived, deletedAt: item.deletedAt,
            blobName: blobName, updatedAt: item.updatedAt)
        try upsertRemoteItem(stored)
    }

    private var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func metadataURL() -> URL { root.appendingPathComponent("vault.json") }

    private func loadMetadata() throws {
        let url = metadataURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(Metadata.self, from: data)
        items = decoded.items
        folders = decoded.folders
        fileTombstones = decoded.fileTombstones ?? []
    }

    private func saveMetadata() throws {
        let data = try JSONEncoder().encode(Metadata(items: items, folders: folders, fileTombstones: fileTombstones))
        try data.write(to: metadataURL(), options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    private struct Metadata: Codable {
        var items: [VaultItem]
        var folders: [VaultFolder]
        var fileTombstones: [VaultItem]?
    }
}