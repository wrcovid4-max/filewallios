import Foundation

/// Per-device bookkeeping that lets iOS take part in last-write-wins sync WITHOUT a Core Data
/// schema change. The vault store has no `updatedAt` column, so the ledger remembers, per id,
/// a hash of the synced fields and the `updatedAt` stamp that goes with that state. When the
/// hash changes, the item was edited locally and gets a fresh stamp.
struct SyncLedger: Codable {
    struct Entry: Codable {
        var hash: String
        var updatedAt: Int64
        var bytesUploaded: Bool
    }

    var files: [String: Entry] = [:]
    var folders: [String: Entry] = [:]
    var settingsSyncedAt: Int64 = 0
    var lastSyncAt: Int64 = 0

    private static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FileWallSync", isDirectory: true).appendingPathComponent("ledger.json")
    }

    static func load() -> SyncLedger {
        guard let data = try? Data(contentsOf: url),
              let ledger = try? JSONDecoder().decode(SyncLedger.self, from: data) else { return SyncLedger() }
        return ledger
    }

    func save() {
        let dir = Self.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.url, options: .atomic) }
    }

    static func erase() { try? FileManager.default.removeItem(at: url) }

    /// The `updatedAt` this device should claim for an item in its current state.
    mutating func stamp(isFile: Bool, id: String, hash: String, firstSeen: Int64, now: Int64) -> Int64 {
        let existing = isFile ? files[id] : folders[id]
        guard var entry = existing else {
            let fresh = Entry(hash: hash, updatedAt: firstSeen, bytesUploaded: false)
            if isFile { files[id] = fresh } else { folders[id] = fresh }
            return firstSeen
        }
        if entry.hash != hash {
            entry.hash = hash
            entry.updatedAt = now
            if isFile { files[id] = entry } else { folders[id] = entry }
        }
        return entry.updatedAt
    }

    mutating func record(isFile: Bool, id: String, hash: String, updatedAt: Int64, bytesUploaded: Bool? = nil) {
        let prior = (isFile ? files[id] : folders[id])?.bytesUploaded ?? false
        let entry = Entry(hash: hash, updatedAt: updatedAt, bytesUploaded: bytesUploaded ?? prior)
        if isFile { files[id] = entry } else { folders[id] = entry }
    }
}
