import Foundation
import SwiftUI
import FileWallKit

/// The one object every screen uses to reach cloud sync — the iOS counterpart of Android's
/// `SyncCoordinator`, producing/consuming the same `users/{uid}/files|folders|meta` documents.
///
/// - **Metadata sync is unconditional; byte sync needs a sync passphrase.** File names, folders and
///   state flags sync as soon as you're signed in. Bytes only leave the device as ciphertext under
///   `SyncCrypto` (PBKDF2 + AES-GCM, identical to Android), so Firebase never sees plaintext.
/// - **Hidden items are included**, flagged `hidden = true`, same as Android.
/// - **Debounced mutation sync.** VaultStore posts after local edits; the app debounces those
///   events before syncing. Foreground and manual sync remain available as fallbacks.
///
/// Known limits (documented, not silent):
/// - A remote item can't switch an existing local item between standard/hidden sides (that needs
///   re-encryption under the other side's key); name, folder, archive and trash changes do apply.
/// - A remote *new* item is only created locally when its bytes can be fetched and decrypted, so
///   an iPhone without the sync passphrase never shows broken, byte-less files.
@MainActor
final class SyncCoordinator: ObservableObject {

    static let shared = SyncCoordinator()

    enum Status: Equatable {
        case signedOut, idle
        case syncing(String)
        case synced(Date)
        case error(String)
    }

    @Published private(set) var status: Status = .signedOut
    @Published private(set) var hasPassphrase = false

    private let transport = FirebaseTransport()
    private let passphrases = SyncPassphraseStore()
    private var ledger = SyncLedger.load()
    private var running = false
    private var pendingMutationSync: Task<Void, Never>?

    var isAvailable: Bool { FirebaseConfig.isConfigured }
    var isSignedIn: Bool { GoogleAuth.shared.isSignedIn }

    private init() {
        hasPassphrase = passphrases.isStored
        status = GoogleAuth.shared.isSignedIn ? .idle : .signedOut
        if ledger.lastSyncAt > 0 {
            status = .synced(Date(timeIntervalSince1970: TimeInterval(ledger.lastSyncAt) / 1000))
        }
    }

    var statusLine: String {
        switch status {
        case .signedOut: return "Signed out"
        case .idle: return "Ready"
        case .syncing(let s): return s
        case .synced(let d): return "Synced " + d.formatted(.relative(presentation: .named))
        case .error(let m): return m
        }
    }

    func setPassphrase(_ value: String) async {
        passphrases.store(value)
        hasPassphrase = true
        await syncNow()
    }

    /// Forget the passphrase and local sync state on this device (cloud data is untouched).
    func resetThisDevice() {
        passphrases.clear()
        hasPassphrase = false
        SyncLedger.erase()
        ledger = SyncLedger()
        status = isSignedIn ? .idle : .signedOut
    }

    /// Foreground hook: sync only if the last pass is older than `minInterval`.
    func syncIfDue(minInterval: TimeInterval = 120) async {
        guard isSignedIn, isAvailable else { return }
        let last = Date(timeIntervalSince1970: TimeInterval(ledger.lastSyncAt) / 1000)
        if Date().timeIntervalSince(last) >= minInterval { await syncNow() }
    }

    /// Debounce local vault edits so a burst of imports or moves produces one sync pass.
    func scheduleMutationSync(after delay: UInt64 = 3_000_000_000) {
        pendingMutationSync?.cancel()
        pendingMutationSync = Task {
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await syncNow()
        }
    }

    // MARK: - The sync pass

    func syncNow() async {
        guard !running else { return }
        guard isAvailable else { status = .error("Cloud sync isn't configured."); return }
        guard isSignedIn else { status = .signedOut; return }
        running = true
        defer { running = false }

        do {
            status = .syncing("Signing in…")
            let googleToken = try await GoogleAuth.shared.validIDToken()
            let uid = try await transport.signIn(googleIDToken: googleToken)
            let passphrase = passphrases.read()

            status = .syncing("Checking for changes…")
            let store = try await VaultService.shared.vaultStore()
            let sides: Set<VaultSideSelector> = [.standard, .hidden]
            let now = Self.ms(Date())

            let remoteFolders = try await transport.listDocuments(collection: "users/\(uid)/folders")
                .compactMap { FolderDoc.fromMap($0) }
            let remoteFiles = try await transport.listDocuments(collection: "users/\(uid)/files")
                .compactMap { FileDoc.fromMap($0) }

            try await syncFolders(uid: uid, store: store, sides: sides, remote: remoteFolders, now: now)
            let skipped = try await syncFiles(uid: uid, store: store, sides: sides, remote: remoteFiles,
                                              passphrase: passphrase, now: now)
            try await syncSettings(uid: uid, now: now)

            ledger.lastSyncAt = Self.ms(Date())
            ledger.save()
            if skipped > 0 && passphrase == nil {
                status = .error("Signed in, but no sync passphrase set — file contents won't sync until one is.")
            } else {
                status = .synced(Date())
            }
        } catch {
            ledger.save()
            status = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: Folders (first: files reference folderId)

    private func syncFolders(uid: String, store: VaultStore, sides: Set<VaultSideSelector>,
                             remote: [FolderDoc], now: Int64) async throws {
        let local = try await store.allFoldersForBackup(sides: sides)
        let localDocs: [FolderDoc] = local.map { f in
            let id = f.id.uuidString.lowercased()
            let hash = Self.folderHash(name: f.name, color: Int64(f.colorIndex), hidden: f.isHidden)
            let stamp = ledger.stamp(isFile: false, id: id, hash: hash, firstSeen: Self.ms(f.dateCreated), now: now)
            return FolderDoc(id: id, ownerUid: uid, name: f.name, parentId: nil, path: "/" + f.name,
                             colorIndex: Int64(f.colorIndex), hidden: f.isHidden, deletedAt: 0,
                             createdAt: Self.ms(f.dateCreated), updatedAt: stamp)
        }
        let actions = SyncReconciler.reconcileSets(local: localDocs, remote: remote)
        for (id, action) in actions {
            switch action {
            case .upsertLocal:
                guard let doc = remote.first(where: { $0.id == id }), let uuid = UUID(uuidString: id) else { continue }
                try await store.upsertSyncedFolder(id: uuid, name: doc.name, colorIndex: Int(doc.colorIndex),
                                                   hidden: doc.hidden, createdAt: Self.date(doc.createdAt))
                ledger.record(isFile: false, id: id,
                              hash: Self.folderHash(name: doc.name, color: doc.colorIndex, hidden: doc.hidden),
                              updatedAt: doc.updatedAt)
            case .deleteLocal:
                if let uuid = UUID(uuidString: id) { try? await store.deleteFolder(id: uuid) }
            case .pushRemote:
                guard var doc = localDocs.first(where: { $0.id == id }) else { continue }
                doc.updatedAt = now
                try await transport.patchDocument(path: "users/\(uid)/folders/\(id)", fields: doc.toMap())
                ledger.record(isFile: false, id: id,
                              hash: Self.folderHash(name: doc.name, color: doc.colorIndex, hidden: doc.hidden),
                              updatedAt: now)
            case .none:
                break
            }
        }
    }

    // MARK: Files

    /// Returns how many items could not move bytes (no passphrase / locked hidden vault / missing object).
    private func syncFiles(uid: String, store: VaultStore, sides: Set<VaultSideSelector>,
                           remote: [FileDoc], passphrase: String?, now: Int64) async throws -> Int {
        let local = try await store.allFilesForBackup(sides: sides)
        let snapshotsByID = Dictionary(local.map { ($0.id.uuidString.lowercased(), $0) },
                                       uniquingKeysWith: { a, _ in a })
        let localDocs: [FileDoc] = local.map { f in
            let id = f.id.uuidString.lowercased()
            let archived: Bool = { if case .archived = f.state { return true } else { return false } }()
            let deleted = f.deletedAt.map(Self.ms) ?? 0
            let hash = Self.fileHash(name: f.name, mime: f.mimeType, folder: f.folderID?.uuidString.lowercased(),
                                     hidden: f.isHidden, archived: archived, deletedAt: deleted)
            let stamp = ledger.stamp(isFile: true, id: id, hash: hash, firstSeen: Self.ms(f.dateAdded), now: now)
            return FileDoc(id: id, ownerUid: uid, name: f.name, mimeType: f.mimeType,
                           category: Self.categoryName(f.category), sizeBytes: f.byteSize,
                           folderId: f.folderID?.uuidString.lowercased(),
                           storagePath: FileDoc.storagePath(uid: uid, id: id), thumbPath: nil, checksum: nil,
                           hidden: f.isHidden, archived: archived, deletedAt: deleted,
                           createdAt: Self.ms(f.dateAdded), updatedAt: stamp)
        }

        var actions = SyncReconciler.reconcileSets(local: localDocs, remote: remote)
        // A passphrase set AFTER metadata was already in sync: push the missing bytes and bump
        // updatedAt so other devices notice and fetch them.
        if passphrase != nil {
            for doc in localDocs where actions[doc.id] == SyncAction.none
                && ledger.files[doc.id]?.bytesUploaded != true && doc.deletedAt == 0 {
                actions[doc.id] = .pushRemote
            }
        }

        var skipped = 0
        for (id, action) in actions {
            status = .syncing("Syncing files…")
            switch action {
            case .upsertLocal:
                guard let doc = remote.first(where: { $0.id == id }), let uuid = UUID(uuidString: id) else { continue }
                if let existing = snapshotsByID[id] {
                    try await applyRemoteState(doc, to: existing, store: store)
                    ledger.record(isFile: true, id: id, hash: Self.hash(of: doc), updatedAt: doc.updatedAt)
                } else {
                    guard let passphrase else { skipped += 1; continue }
                    do {
                        try await importRemoteFile(doc, uuid: uuid, uid: uid, store: store, passphrase: passphrase)
                        ledger.record(isFile: true, id: id, hash: Self.hash(of: doc),
                                      updatedAt: doc.updatedAt, bytesUploaded: true)
                    } catch {
                        skipped += 1      // missing object / locked hidden key: retry on the next pass
                    }
                }
            case .deleteLocal:
                if let existing = snapshotsByID[id], existing.deletedAt == nil, let uuid = UUID(uuidString: id) {
                    try await store.trash(id: uuid)
                }
                if let doc = remote.first(where: { $0.id == id }) {
                    ledger.record(isFile: true, id: id, hash: Self.hash(of: doc), updatedAt: doc.updatedAt)
                }
            case .pushRemote:
                guard var doc = localDocs.first(where: { $0.id == id }), let uuid = UUID(uuidString: id),
                      let snap = snapshotsByID[id] else { continue }
                var uploaded = false
                let alreadyUp = ledger.files[id]?.bytesUploaded == true
                if !alreadyUp {
                    if let passphrase {
                        do {
                            let side: VaultSideSelector = snap.isHidden ? .hidden : .standard
                            let plain = try await VaultService.shared.decryptedData(for: uuid, side: side)
                            let cipher = try SyncCrypto.encrypt(plain, passphrase: passphrase)
                            try await transport.upload(path: doc.storagePath, bytes: cipher)
                            doc.checksum = SyncCrypto.sha256Tag(cipher)
                            uploaded = true
                        } catch { skipped += 1 }
                    } else { skipped += 1 }
                }
                doc.updatedAt = now
                try await transport.patchDocument(path: "users/\(uid)/files/\(id)",
                                                  fields: doc.toMap(includeChecksum: uploaded))
                ledger.record(isFile: true, id: id, hash: Self.hash(of: doc), updatedAt: now,
                              bytesUploaded: uploaded ? true : nil)
            case .none:
                break
            }
        }
        return skipped
    }

    /// Apply a newer remote record to an item that already exists locally.
    private func applyRemoteState(_ doc: FileDoc, to local: VaultFileSnapshot, store: VaultStore) async throws {
        guard let id = UUID(uuidString: doc.id) else { return }
        if doc.name != local.name { try await store.rename(id: id, to: doc.name) }

        let remoteFolder = doc.folderId.flatMap { UUID(uuidString: $0) }
        if remoteFolder != local.folderID { try? await store.move(id: id, toFolder: remoteFolder) }

        let isTrashed = local.deletedAt != nil
        if doc.deletedAt > 0 {
            if !isTrashed { try await store.trash(id: id) }
        } else {
            if isTrashed { try await store.restore(id: id) }
            let isArchived: Bool = { if case .archived = local.state { return true } else { return false } }()
            if doc.archived != isArchived {
                if doc.archived { try await store.archive(id: id) } else { try await store.unarchive(id: id) }
            }
        }
    }

    /// Download → decrypt (sync passphrase) → re-encrypt under this device's side key → register.
    private func importRemoteFile(_ doc: FileDoc, uuid: UUID, uid: String, store: VaultStore,
                                  passphrase: String) async throws {
        guard let cipher = try await transport.download(path: doc.storagePath) else { throw SyncError.badResponse }
        let plain = try SyncCrypto.decrypt(cipher, passphrase: passphrase)
        let side: VaultSideSelector = doc.hidden ? .hidden : .standard
        let key = try await VaultService.shared.keyStore.vaultKey(for: side.keySide)
        let blob = try ChunkedCipher().encrypt(plain, using: key)

        try FileManager.default.createDirectory(at: AppEnvironment.vaultDirectory, withIntermediateDirectories: true)
        try blob.write(to: AppEnvironment.vaultDirectory.appendingPathComponent(uuid.uuidString), options: .atomic)

        try await store.importRestored(
            id: uuid, name: doc.name, category: VaultCategory(mimeType: doc.mimeType), mimeType: doc.mimeType,
            byteSize: Int64(blob.count), folderID: doc.folderId.flatMap { UUID(uuidString: $0) },
            hidden: doc.hidden, archived: doc.archived,
            deletedAt: doc.deletedAt > 0 ? Self.date(doc.deletedAt) : nil,
            dateAdded: Self.date(doc.createdAt))
    }

    // MARK: Settings — cosmetic only (theme); security posture stays per-device on purpose

    private func syncSettings(uid: String, now: Int64) async throws {
        let path = "users/\(uid)/meta/settings"
        let remote = try await transport.getDocument(path: path)
        var remoteUpdated: Int64 = 0
        if let v = remote?["updatedAt"] ?? nil, let n = v as? Int64 { remoteUpdated = n }

        if let remote, remoteUpdated > ledger.settingsSyncedAt {
            if let theme = (remote["theme"] ?? nil) as? String,
               let mapped = Appearance(rawValue: theme.lowercased()) {
                UserDefaults.standard.set(mapped.rawValue, forKey: Pref.appearance)
            }
            ledger.settingsSyncedAt = remoteUpdated
        } else {
            let theme = (UserDefaults.standard.string(forKey: Pref.appearance) ?? Appearance.system.rawValue).uppercased()
            try await transport.patchDocument(path: path, fields: ["theme": theme, "updatedAt": now])
            ledger.settingsSyncedAt = now
        }
    }

    // MARK: Helpers

    private static func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    private static func categoryName(_ c: VaultCategory) -> String {
        switch c {
        case .photo: return "PHOTO"
        case .video: return "VIDEO"
        case .document: return "DOC"
        case .other: return "OTHER"
        }
    }

    private static func folderHash(name: String, color: Int64, hidden: Bool) -> String {
        "\(name)|\(color)|\(hidden)"
    }

    private static func fileHash(name: String, mime: String, folder: String?, hidden: Bool,
                                 archived: Bool, deletedAt: Int64) -> String {
        "\(name)|\(mime)|\(folder ?? "")|\(hidden)|\(archived)|\(deletedAt)"
    }

    private static func hash(of doc: FileDoc) -> String {
        fileHash(name: doc.name, mime: doc.mimeType, folder: doc.folderId?.lowercased(),
                 hidden: doc.hidden, archived: doc.archived, deletedAt: doc.deletedAt)
    }
}
