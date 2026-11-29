import Foundation

enum VaultSection: String, CaseIterable, Identifiable {
    case unlocked = "Unlocked", hidden = "Hidden", archived = "Archive", deleted = "Recently Deleted"
    var id: String { rawValue }
}

enum VaultSort: String, CaseIterable, Identifiable {
    case date = "Date Added", name = "Name", size = "Size", type = "Type"
    var id: String { rawValue }
}

struct VaultItem: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var mimeType: String
    var sizeBytes: Int64
    var addedAt: Int64
    var folderId: String?
    var hidden: Bool
    var archived: Bool
    var deletedAt: Int64
    var blobName: String
    var updatedAt: Int64? = nil

    var modifiedAt: Int64 { updatedAt ?? addedAt }
    var fileExtension: String { URL(fileURLWithPath: name).pathExtension.lowercased() }
    var category: String {
        if mimeType.hasPrefix("image/") { return "Images" }
        if mimeType.hasPrefix("video/") { return "Videos" }
        if mimeType.hasPrefix("audio/") { return "Audio" }
        if mimeType == "application/pdf" { return "PDFs" }
        if mimeType.contains("presentation") || ["ppt", "pptx", "key"].contains(fileExtension) { return "Presentations" }
        if mimeType.contains("spreadsheet") || ["xls", "xlsx", "numbers", "csv"].contains(fileExtension) { return "Spreadsheets" }
        if mimeType.contains("word") || ["doc", "docx", "pages", "rtf"].contains(fileExtension) { return "Documents" }
        return "Other"
    }
}

struct VaultFolder: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var colorIndex: Int
    var createdAt: Int64
    var hidden: Bool
    var deletedAt: Int64? = nil
    var updatedAt: Int64? = nil

    var modifiedAt: Int64 { updatedAt ?? createdAt }
    var isDeleted: Bool { (deletedAt ?? 0) > 0 }
}

struct VaultManifest: Codable {
    var version: Int
    var createdAt: Int64
    var folders: [ManifestFolder]
    var items: [ManifestItem]

    struct ManifestFolder: Codable {
        var id: String
        var name: String
        var colorIndex: Int
        var createdAt: Int64
        var hidden: Bool
    }

    struct ManifestItem: Codable {
        var id: String
        var name: String
        var mimeType: String
        var sizeBytes: Int64
        var addedAt: Int64
        var folderId: String?
        var hidden: Bool
        var archived: Bool
        var deletedAt: Int64
        var entry: String

        enum CodingKeys: String, CodingKey {
            case id, name, mimeType, sizeBytes, addedAt, folderId, hidden, archived, deletedAt, entry
        }

        init(id: String, name: String, mimeType: String, sizeBytes: Int64, addedAt: Int64,
             folderId: String?, hidden: Bool, archived: Bool, deletedAt: Int64, entry: String) {
            self.id = id; self.name = name; self.mimeType = mimeType; self.sizeBytes = sizeBytes
            self.addedAt = addedAt; self.folderId = folderId; self.hidden = hidden
            self.archived = archived; self.deletedAt = deletedAt; self.entry = entry
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            mimeType = try values.decode(String.self, forKey: .mimeType)
            sizeBytes = try values.decode(Int64.self, forKey: .sizeBytes)
            addedAt = try values.decode(Int64.self, forKey: .addedAt)
            folderId = try values.decodeIfPresent(String.self, forKey: .folderId)
            hidden = try values.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
            archived = try values.decodeIfPresent(Bool.self, forKey: .archived) ?? false
            deletedAt = try values.decodeIfPresent(Int64.self, forKey: .deletedAt) ?? 0
            entry = try values.decode(String.self, forKey: .entry)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(id, forKey: .id)
            try values.encode(name, forKey: .name)
            try values.encode(mimeType, forKey: .mimeType)
            try values.encode(sizeBytes, forKey: .sizeBytes)
            try values.encode(addedAt, forKey: .addedAt)
            if let folderId { try values.encode(folderId, forKey: .folderId) }
            else { try values.encodeNil(forKey: .folderId) }
            try values.encode(hidden, forKey: .hidden)
            try values.encode(archived, forKey: .archived)
            try values.encode(deletedAt, forKey: .deletedAt)
            try values.encode(entry, forKey: .entry)
        }
    }
}