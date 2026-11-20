import Foundation

/// Firestore document shapes — identical field names/types to Android's `FirebaseDocs.kt`
/// so both apps read and write the same `users/{uid}/files|folders/{id}` documents.
/// Timestamps are epoch milliseconds (Long on Android). `updatedAt` is the referee.
protocol SyncDoc {
    var id: String { get }
    var updatedAt: Int64 { get }
    var deletedAt: Int64 { get }
}

struct FileDoc: SyncDoc, Equatable {
    var id: String
    var ownerUid: String
    var name: String
    var mimeType: String
    var category: String          // PHOTO | VIDEO | DOC | OTHER
    var sizeBytes: Int64
    var width: Int64 = 0
    var height: Int64 = 0
    var folderId: String?
    var storagePath: String
    var thumbPath: String?
    var checksum: String?
    var hidden: Bool
    var archived: Bool
    var deletedAt: Int64
    var status: String = "ready"
    var createdAt: Int64
    var updatedAt: Int64

    static func storagePath(uid: String, id: String) -> String { "users/\(uid)/files/\(id)" }

    /// Fields written on every push. `checksum` is added by the caller only when bytes were uploaded.
    func toMap(includeChecksum: Bool) -> [String: Any?] {
        var m: [String: Any?] = [
            "id": id, "ownerUid": ownerUid, "name": name, "mimeType": mimeType,
            "category": category, "sizeBytes": sizeBytes, "width": width, "height": height,
            "folderId": folderId, "storagePath": storagePath, "thumbPath": thumbPath,
            "hidden": hidden, "archived": archived, "deletedAt": deletedAt,
            "status": status, "createdAt": createdAt, "updatedAt": updatedAt
        ]
        if includeChecksum { m["checksum"] = checksum }
        return m
    }

    static func fromMap(_ m: [String: Any?]) -> FileDoc? {
        guard let id = m.str("id") else { return nil }
        let uid = m.str("ownerUid") ?? ""
        return FileDoc(
            id: id, ownerUid: uid,
            name: m.str("name") ?? "",
            mimeType: m.str("mimeType") ?? "application/octet-stream",
            category: m.str("category") ?? "OTHER",
            sizeBytes: m.int("sizeBytes"), width: m.int("width"), height: m.int("height"),
            folderId: m.str("folderId"),
            storagePath: m.str("storagePath") ?? storagePath(uid: uid, id: id),
            thumbPath: m.str("thumbPath"), checksum: m.str("checksum"),
            hidden: m.bool("hidden"), archived: m.bool("archived"),
            deletedAt: m.int("deletedAt"), status: m.str("status") ?? "ready",
            createdAt: m.int("createdAt"), updatedAt: m.int("updatedAt"))
    }
}

struct FolderDoc: SyncDoc, Equatable {
    var id: String
    var ownerUid: String
    var name: String
    var parentId: String?
    var path: String
    var colorIndex: Int64
    var hidden: Bool
    var deletedAt: Int64
    var createdAt: Int64
    var updatedAt: Int64

    func toMap() -> [String: Any?] {
        ["id": id, "ownerUid": ownerUid, "name": name, "parentId": parentId, "path": path,
         "colorIndex": colorIndex, "hidden": hidden, "deletedAt": deletedAt,
         "createdAt": createdAt, "updatedAt": updatedAt]
    }

    static func fromMap(_ m: [String: Any?]) -> FolderDoc? {
        guard let id = m.str("id") else { return nil }
        return FolderDoc(
            id: id, ownerUid: m.str("ownerUid") ?? "", name: m.str("name") ?? "",
            parentId: m.str("parentId"), path: m.str("path") ?? "/",
            colorIndex: m.int("colorIndex"), hidden: m.bool("hidden"),
            deletedAt: m.int("deletedAt"), createdAt: m.int("createdAt"), updatedAt: m.int("updatedAt"))
    }
}

private extension Dictionary where Key == String, Value == Any? {
    func str(_ k: String) -> String? { (self[k] ?? nil) as? String }
    func bool(_ k: String) -> Bool { ((self[k] ?? nil) as? Bool) ?? false }
    func int(_ k: String) -> Int64 {
        switch self[k] ?? nil {
        case let v as Int64: return v
        case let v as Int: return Int64(v)
        case let v as Double: return Int64(v)
        case let v as String: return Int64(v) ?? 0
        default: return 0
        }
    }
}

/// Device-agnostic merge rules — a direct port of Android's `SyncReconciler`.
/// Pure, total and idempotent: it can never invent a record or produce a duplicate.
enum SyncAction { case upsertLocal, deleteLocal, pushRemote, none }

enum SyncReconciler {
    static func reconcile<T: SyncDoc>(local: T?, remote: T?) -> SyncAction {
        switch (local, remote) {
        case (nil, nil): return .none
        case (nil, let r?): return r.deletedAt > 0 ? .none : .upsertLocal
        case (_?, nil): return .pushRemote
        case (let l?, let r?):
            if r.updatedAt > l.updatedAt { return r.deletedAt > 0 ? .deleteLocal : .upsertLocal }
            if l.updatedAt > r.updatedAt { return .pushRemote }
            return .none
        }
    }

    static func reconcileSets<T: SyncDoc>(local: [T], remote: [T]) -> [String: SyncAction] {
        let l = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let r = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String: SyncAction] = [:]
        for id in Set(l.keys).union(r.keys) { out[id] = reconcile(local: l[id], remote: r[id]) }
        return out
    }
}
