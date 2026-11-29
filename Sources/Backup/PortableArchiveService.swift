import Foundation
import ZIPFoundation

@MainActor
final class PortableArchiveService {
    struct RestoreResult { let files: Int; let folders: Int }
    private let vault: VaultStore

    init(vault: VaultStore) { self.vault = vault }

    func exportArchive(to destination: URL, passphrase: String) async throws {
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent("FileWallExport-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: staging.path)
        defer { try? manager.removeItem(at: staging) }

        let manifestItems = vault.items.map {
            VaultManifest.ManifestItem(id: $0.id, name: $0.name, mimeType: $0.mimeType,
                sizeBytes: $0.sizeBytes, addedAt: $0.addedAt, folderId: $0.folderId,
                hidden: $0.hidden, archived: $0.archived, deletedAt: $0.deletedAt, entry: "blobs/\($0.id)")
        }
        let manifestFolders = vault.folders.filter { !$0.isDeleted }.map {
            VaultManifest.ManifestFolder(id: $0.id, name: $0.name, colorIndex: $0.colorIndex,
                createdAt: $0.createdAt, hidden: $0.hidden)
        }
        let manifest = VaultManifest(version: 2, createdAt: Int64(Date().timeIntervalSince1970 * 1000),
                                     folders: manifestFolders, items: manifestItems)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let manifestURL = staging.appendingPathComponent("manifest.json")
        try encoder.encode(manifest).write(to: manifestURL)

        let zipURL = staging.appendingPathComponent("payload.zip")
        guard let archive = Archive(url: zipURL, accessMode: .create) else {
            throw NSError(domain: "FileWallArchive", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not create backup archive."])
        }
        try archive.addEntry(with: "manifest.json", fileURL: manifestURL, compressionMethod: .deflate)
        for item in vault.items {
            let plain = staging.appendingPathComponent("source-\(UUID().uuidString)")
            try vault.exportDecrypted(item, to: plain)
            try archive.addEntry(with: "blobs/\(item.id)", fileURL: plain, compressionMethod: .deflate)
            try? manager.removeItem(at: plain)
        }
        try PortableArchiveCipher.encrypt(zip: zipURL, to: destination, passphrase: passphrase)
    }

    func restoreArchive(from source: URL, passphrase: String) async throws -> RestoreResult {
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent("FileWallRestore-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: staging.path)
        defer { try? manager.removeItem(at: staging) }

        let zipURL = staging.appendingPathComponent("verified.zip")
        try PortableArchiveCipher.decrypt(source: source, to: zipURL, passphrase: passphrase)
        guard let archive = Archive(url: zipURL, accessMode: .read),
              let manifestEntry = archive["manifest.json"] else {
            throw NSError(domain: "FileWallArchive", code: 3, userInfo: [NSLocalizedDescriptionKey: "Backup manifest is missing."])
        }
        let manifestURL = staging.appendingPathComponent("manifest.json")
        _ = try archive.extract(manifestEntry, to: manifestURL)
        let manifest = try JSONDecoder().decode(VaultManifest.self, from: Data(contentsOf: manifestURL))
        // Unknown future manifest versions are read permissively; known fields remain compatible.
        for folder in manifest.folders {
            vault.upsertFolder(VaultFolder(id: folder.id, name: folder.name, colorIndex: folder.colorIndex,
                createdAt: folder.createdAt, hidden: folder.hidden, updatedAt: folder.createdAt))
        }
        var restored = 0
        for item in manifest.items {
            let expectedEntry = "blobs/\(item.id)"
            guard item.entry == expectedEntry, let entry = archive[expectedEntry] else { continue }
            let stagedFile = staging.appendingPathComponent("item-\(restored).bin")
            _ = try archive.extract(entry, to: stagedFile)
            try vault.importPlaintext(item, from: stagedFile)
            try? manager.removeItem(at: stagedFile)
            restored += 1
        }
        return RestoreResult(files: restored, folders: manifest.folders.count)
    }
}