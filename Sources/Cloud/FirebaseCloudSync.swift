import Foundation
import CryptoKit
import Security

@MainActor
final class FirebaseCloudSync {
    struct SyncResult { let uploaded: Int; let downloaded: Int; let metadataOnly: Int }
    private let service = "com.filewall.ios.firebase"
    private let account = "refresh-token"
    private let passphraseAccount = "sync-passphrase"
    private let session = URLSession(configuration: .default)
    private var idToken: String?
    private var tokenExpiry = Date.distantPast
    private(set) var uid: String?
    private(set) var email: String?

    private var apiKey: String? { Bundle.main.object(forInfoDictionaryKey: "FirebaseAPIKey") as? String }
    private var projectID: String? { Bundle.main.object(forInfoDictionaryKey: "FirebaseProjectID") as? String }
    private var bucket: String? { Bundle.main.object(forInfoDictionaryKey: "FirebaseStorageBucket") as? String }
    var isConfigured: Bool { apiKey?.isEmpty == false && projectID?.isEmpty == false && bucket?.isEmpty == false }
    var isSignedIn: Bool { readKeychain(account: account) != nil }

    private struct AuthResponse: Decodable {
        let idToken: String
        let refreshToken: String
        let localId: String
        let email: String?
        let expiresIn: String
        enum CodingKeys: String, CodingKey {
            case idToken = "idToken", refreshToken = "refreshToken", localId = "localId", email, expiresIn
        }
    }

    private struct RefreshResponse: Decodable {
        let idToken: String
        let refreshToken: String
        let userId: String
        let expiresIn: String
        enum CodingKeys: String, CodingKey {
            case idToken = "id_token", refreshToken = "refresh_token", userId = "user_id", expiresIn = "expires_in"
        }
    }

    func connect(googleAccessToken: String) async throws {
        guard let apiKey else { throw cloudError("Firebase is not configured in this build.") }
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": "access_token=\(formEncode(googleAccessToken))&providerId=google.com",
            "requestUri": "https://localhost",
            "returnIdpCredential": true,
            "returnSecureToken": true
        ])
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        try saveKeychain(auth.refreshToken, account: account)
        idToken = auth.idToken
        tokenExpiry = Date().addingTimeInterval(TimeInterval(Int(auth.expiresIn) ?? 3600) - 60)
        uid = auth.localId
        email = auth.email
    }

    func setSyncPassphrase(_ passphrase: String) throws {
        guard passphrase.utf8.count >= 8 else { throw cloudError("Use a sync passphrase of at least 8 UTF-8 bytes.") }
        try saveKeychain(passphrase, account: passphraseAccount)
    }

    func syncPassphraseIsSet() -> Bool { readKeychain(account: passphraseAccount) != nil }

    func signOut() {
        idToken = nil
        tokenExpiry = .distantPast
        uid = nil
        email = nil
        deleteKeychain(account: account)
        deleteKeychain(account: passphraseAccount)
    }

    func syncNow(vault: VaultStore) async throws -> SyncResult {
        guard isConfigured else { throw cloudError("Firebase project settings are missing from Info.plist.") }
        let token = try await bearerToken()
        guard let uid else { throw cloudError("Connect a Google account to Firebase first.") }
        let passphrase = readKeychain(account: passphraseAccount)

        let remoteFolders = try await fetchCollection("folders", uid: uid, token: token).compactMap(decodeFolder)
        let remoteFiles = try await fetchCollection("files", uid: uid, token: token).compactMap(decodeFile)
        var uploaded = 0
        var downloaded = 0
        var metadataOnly = 0

        let localFolders = vault.folders
        let remoteFolderIDs = Set(remoteFolders.map(\.folder.id))
        for remote in remoteFolders {
            if let local = localFolders.first(where: { $0.id == remote.folder.id }) {
                if remote.updatedAt > local.modifiedAt { vault.upsertFolder(remote.folder) }
                else if local.modifiedAt > remote.updatedAt { try await pushFolder(local, uid: uid, token: token); uploaded += 1 }
            } else {
                vault.upsertFolder(remote.folder)
                downloaded += 1
            }
        }
        for local in localFolders where !remoteFolderIDs.contains(local.id) {
            try await pushFolder(local, uid: uid, token: token)
            uploaded += 1
        }

        let localFiles = vault.items
        let pendingTombstones = vault.fileTombstones
        let tombstonesByID = Dictionary(uniqueKeysWithValues: pendingTombstones.map { ($0.id, $0) })
        let remoteIDs = Set(remoteFiles.map(\.item.id))
        for remote in remoteFiles {
            if let tombstone = tombstonesByID[remote.item.id] {
                if tombstone.modifiedAt >= remote.updatedAt {
                    try await pushFile(tombstone, vault: vault, uid: uid, token: token, passphrase: nil)
                    uploaded += 1
                    try vault.clearFileTombstone(tombstone.id)
                    continue
                } else {
                    try vault.clearFileTombstone(tombstone.id)
                }
            }
            let local = localFiles.first(where: { $0.id == remote.item.id })
            if let local, local.modifiedAt > remote.updatedAt {
                try await pushFile(local, vault: vault, uid: uid, token: token, passphrase: passphrase)
                uploaded += 1
                continue
            }
            if let local, local.modifiedAt == remote.updatedAt {
                if let passphrase, remote.status != "ready", vault.hasBlob(for: local) {
                    try await pushFile(local, vault: vault, uid: uid, token: token, passphrase: passphrase)
                    uploaded += 1
                } else if let passphrase, remote.status == "ready", !vault.hasBlob(for: local) {
                    try await pullFile(remote, vault: vault, uid: uid, token: token, passphrase: passphrase)
                    downloaded += 1
                } else if remote.status != "ready" || (passphrase == nil && !vault.hasBlob(for: local)) {
                    metadataOnly += 1
                }
                continue
            }
            if local == nil && remote.item.deletedAt > 0 { continue }
            if local == nil || remote.updatedAt > (local?.modifiedAt ?? 0) {
                try vault.upsertRemoteItem(remote.item)
                if remote.item.deletedAt == 0, passphrase != nil, remote.status == "ready" {
                    try await pullFile(remote, vault: vault, uid: uid, token: token, passphrase: passphrase!)
                    downloaded += 1
                } else if remote.status == "ready" && passphrase == nil {
                    metadataOnly += 1
                }
            }
        }
        for local in localFiles where !remoteIDs.contains(local.id) {
            try await pushFile(local, vault: vault, uid: uid, token: token, passphrase: passphrase)
            uploaded += 1
            if passphrase == nil { metadataOnly += 1 }
        }

        for tombstone in pendingTombstones where !remoteIDs.contains(tombstone.id) {
            try await pushFile(tombstone, vault: vault, uid: uid, token: token, passphrase: nil)
            uploaded += 1
            try vault.clearFileTombstone(tombstone.id)
        }
        try await syncSettings(uid: uid, token: token)
        return SyncResult(uploaded: uploaded, downloaded: downloaded, metadataOnly: metadataOnly)
    }

    private struct RemoteFile {
        let item: VaultItem
        let updatedAt: Int64
        let status: String
    }

    private struct RemoteFolder {
        let folder: VaultFolder
        let updatedAt: Int64
    }

    private func pushFolder(_ folder: VaultFolder, uid: String, token: String) async throws {
        let fields: [String: Any] = [
            "id": stringField(folder.id), "ownerUid": stringField(uid), "name": stringField(folder.name),
            "parentId": nullField(), "path": stringField("/" + folder.name),
            "colorIndex": integerField(Int64(folder.colorIndex)), "hidden": booleanField(folder.hidden),
            "deletedAt": integerField(folder.deletedAt ?? 0), "createdAt": integerField(folder.createdAt),
            "updatedAt": integerField(folder.modifiedAt)
        ]
        try await patchDocument("folders", id: folder.id, uid: uid, fields: fields, token: token)
    }

    private func pushFile(_ item: VaultItem, vault: VaultStore, uid: String, token: String, passphrase: String?) async throws {
        var checksum: String?
        var status = "metadata_only"
        if let passphrase {
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("filewall-sync-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            let plaintext = staging.appendingPathComponent("payload.plain")
            let encrypted = staging.appendingPathComponent("payload.enc")
            try vault.exportDecrypted(item, to: plaintext)
            try SyncCrypto.encryptFile(source: plaintext, destination: encrypted, passphrase: passphrase)
            try await uploadStorageFile(encrypted, path: "users/\(uid)/files/\(item.id)", token: token)
            checksum = try checksumFile(encrypted)
            status = "ready"
        }
        let category: String
        switch item.category {
        case "Images": category = "PHOTO"
        case "Videos": category = "VIDEO"
        case "Documents", "PDFs", "Presentations", "Spreadsheets": category = "DOC"
        default: category = "OTHER"
        }
        let fields: [String: Any] = [
            "id": stringField(item.id), "ownerUid": stringField(uid), "name": stringField(item.name),
            "mimeType": stringField(item.mimeType), "category": stringField(category),
            "sizeBytes": integerField(item.sizeBytes), "width": integerField(0), "height": integerField(0),
            "folderId": item.folderId.map(stringField) ?? nullField(),
            "storagePath": stringField("users/\(uid)/files/\(item.id)"), "thumbPath": nullField(),
            "checksum": checksum.map(stringField) ?? nullField(), "hidden": booleanField(item.hidden),
            "archived": booleanField(item.archived), "deletedAt": integerField(item.deletedAt),
            "status": stringField(status), "createdAt": integerField(item.addedAt),
            "updatedAt": integerField(item.modifiedAt)
        ]
        try await patchDocument("files", id: item.id, uid: uid, fields: fields, token: token)
    }

    private func pullFile(_ remote: RemoteFile, vault: VaultStore, uid: String, token: String, passphrase: String) async throws {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("filewall-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let encrypted = try await downloadStorageFile(
            path: "users/\(uid)/files/\(remote.item.id)", token: token, destination: staging.appendingPathComponent("payload.enc")
        )
        let plaintext = staging.appendingPathComponent("payload.plain")
        try SyncCrypto.decryptFile(source: encrypted, destination: plaintext, passphrase: passphrase)
        try vault.writeIncomingPlaintextFile(plaintext, for: remote.item)
    }


    private func fetchCollection(_ collection: String, uid: String, token: String) async throws -> [[String: Any]] {
        let url = firestoreURL("users/\(uid)/\(collection)")
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["documents"] as? [[String: Any]] ?? []
    }


    private func syncSettings(uid: String, token: String) async throws {
        let url = firestoreURL("users/\(uid)/meta/settings")
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        var remoteFields: [String: Any]?
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            remoteFields = nil
        } else {
            try check(response, data: data)
            remoteFields = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["fields"] as? [String: Any]
        }

        let defaults = UserDefaults.standard
        let localUpdated = (defaults.object(forKey: "filewall.settings.updatedAt") as? NSNumber)?.int64Value ?? 0
        let remoteUpdated = remoteFields.map { intValue($0, "updatedAt") } ?? 0
        if let remoteFields, remoteUpdated >= localUpdated && remoteUpdated > 0 {
            if let theme = stringValue(remoteFields, "theme") {
                defaults.set(theme.lowercased(), forKey: "filewall.theme")
            }
            if let grid = (remoteFields["gridView"] as? [String: Any])?["booleanValue"] as? Bool {
                defaults.set(grid, forKey: "filewall.gridView")
            }
            if let sort = stringValue(remoteFields, "sortField") {
                let localSort: String
                switch sort {
                case "NAME": localSort = "Name"
                case "SIZE": localSort = "Size"
                case "TYPE": localSort = "Type"
                default: localSort = "Date Added"
                }
                defaults.set(localSort, forKey: "filewall.sortField")
            }
            if let ascending = (remoteFields["sortAscending"] as? [String: Any])?["booleanValue"] as? Bool {
                defaults.set(ascending, forKey: "filewall.sortAscending")
            }
            if let previews = (remoteFields["showDocPreviews"] as? [String: Any])?["booleanValue"] as? Bool {
                defaults.set(previews, forKey: "filewall.showDocPreviews")
            }
            defaults.set(remoteUpdated, forKey: "filewall.settings.updatedAt")
        } else {
            let localSort: String
            switch defaults.string(forKey: "filewall.sortField") ?? "Date Added" {
            case "Name": localSort = "NAME"
            case "Size": localSort = "SIZE"
            case "Type": localSort = "TYPE"
            default: localSort = "DATE_ADDED"
            }
            let updated = max(Int64(Date().timeIntervalSince1970 * 1000), localUpdated + 1)
            let fields: [String: Any] = [
                "theme": stringField((defaults.string(forKey: "filewall.theme") ?? "system").uppercased()),
                "gridView": booleanField(defaults.object(forKey: "filewall.gridView") as? Bool ?? true),
                "sortField": stringField(localSort),
                "sortAscending": booleanField(defaults.object(forKey: "filewall.sortAscending") as? Bool ?? false),
                "showDocPreviews": booleanField(defaults.object(forKey: "filewall.showDocPreviews") as? Bool ?? true),
                "updatedAt": integerField(updated)
            ]
            var patch = URLRequest(url: url)
            patch.httpMethod = "PATCH"
            patch.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            patch.setValue("application/json", forHTTPHeaderField: "Content-Type")
            patch.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
            let (patchData, patchResponse) = try await session.data(for: patch)
            try check(patchResponse, data: patchData)
            defaults.set(updated, forKey: "filewall.settings.updatedAt")
        }
    }

    private func patchDocument(_ collection: String, id: String, uid: String, fields: [String: Any], token: String) async throws {
        let url = firestoreURL("users/\(uid)/\(collection)/\(id)")
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
    }

    private func firestoreURL(_ path: String) -> URL {
        URL(string: "https://firestore.googleapis.com/v1/projects/\(projectID!)/databases/(default)/documents/\(path)")!
    }

    private func uploadStorage(_ data: Data, path: String, token: String) async throws {
        var components = URLComponents(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket!)/o")!
        components.queryItems = [URLQueryItem(name: "uploadType", value: "media"), URLQueryItem(name: "name", value: path)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, from: data)
        try check(response, data: data)
    }

    private func uploadStorageFile(_ file: URL, path: String, token: String) async throws {
        var components = URLComponents(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket!)/o")!
        components.queryItems = [URLQueryItem(name: "uploadType", value: "media"), URLQueryItem(name: "name", value: path)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, fromFile: file)
        try check(response, data: data)
    }

    private func downloadStorageFile(path: String, token: String, destination: URL) async throws -> URL {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        var request = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket!)/o/\(encoded)?alt=media")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (temporary, response) = try await session.download(for: request)
        try check(response, data: Data())
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    private func checksumFile(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func downloadStorage(path: String, token: String) async throws -> Data {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        var request = URLRequest(url: URL(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket!)/o/\(encoded)?alt=media")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        return data
    }

    private func decodeFile(_ document: [String: Any]) -> RemoteFile? {
        let fields = document["fields"] as? [String: Any] ?? [:]
        guard let id = stringValue(fields, "id"), let name = stringValue(fields, "name") else { return nil }
        let folderId = stringValue(fields, "folderId")
        let updated = intValue(fields, "updatedAt")
        let item = VaultItem(id: id, name: name, mimeType: stringValue(fields, "mimeType") ?? "application/octet-stream",
            sizeBytes: intValue(fields, "sizeBytes"), addedAt: intValue(fields, "createdAt"), folderId: folderId,
            hidden: boolValue(fields, "hidden"), archived: boolValue(fields, "archived"),
            deletedAt: intValue(fields, "deletedAt"), blobName: id + ".fw", updatedAt: updated)
        return RemoteFile(item: item, updatedAt: updated, status: stringValue(fields, "status") ?? "ready")
    }

    private func decodeFolder(_ document: [String: Any]) -> RemoteFolder? {
        let fields = document["fields"] as? [String: Any] ?? [:]
        guard let id = stringValue(fields, "id"), let name = stringValue(fields, "name") else { return nil }
        let updated = intValue(fields, "updatedAt")
        let deletedAt = intValue(fields, "deletedAt")
        let folder = VaultFolder(id: id, name: name, colorIndex: Int(intValue(fields, "colorIndex")),
            createdAt: intValue(fields, "createdAt"), hidden: boolValue(fields, "hidden"),
            deletedAt: deletedAt, updatedAt: updated)
        return RemoteFolder(folder: folder, updatedAt: updated)
    }

    private func stringField(_ value: String) -> [String: Any] { ["stringValue": value] }
    private func integerField(_ value: Int64) -> [String: Any] { ["integerValue": String(value)] }
    private func booleanField(_ value: Bool) -> [String: Any] { ["booleanValue": value] }
    private func nullField() -> [String: Any] { ["nullValue": NSNull()] }

    private func stringValue(_ fields: [String: Any], _ key: String) -> String? {
        (fields[key] as? [String: Any])?["stringValue"] as? String
    }
    private func intValue(_ fields: [String: Any], _ key: String) -> Int64 {
        let raw = (fields[key] as? [String: Any])?["integerValue"]
        if let value = raw as? String { return Int64(value) ?? 0 }
        if let value = raw as? NSNumber { return value.int64Value }
        return 0
    }
    private func boolValue(_ fields: [String: Any], _ key: String) -> Bool {
        (fields[key] as? [String: Any])?["booleanValue"] as? Bool ?? false
    }

    private func bearerToken() async throws -> String {
        if let idToken, tokenExpiry > Date() { return idToken }
        guard let refresh = readKeychain(account: account), let apiKey else {
            throw cloudError("Connect your Google account to Firebase first.")
        }
        var components = URLComponents(string: "https://securetoken.googleapis.com/v1/token")!
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("grant_type=refresh_token&refresh_token=\(formEncode(refresh))".utf8)
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        let result = try JSONDecoder().decode(RefreshResponse.self, from: data)
        try saveKeychain(result.refreshToken, account: account)
        idToken = result.idToken
        tokenExpiry = Date().addingTimeInterval(TimeInterval(Int(result.expiresIn) ?? 3600) - 60)
        uid = result.userId
        return result.idToken
    }

    private func saveKeychain(_ value: String, account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let result = SecItemAdd(insert as CFDictionary, nil)
            guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        } else if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    private func readKeychain(account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func deleteKeychain(account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary)
    }

    private func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw cloudError("Firebase request failed: \(String(data: data, encoding: .utf8) ?? "unknown error")")
        }
    }

    private func cloudError(_ message: String) -> NSError {
        NSError(domain: "FileWallFirebase", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

}