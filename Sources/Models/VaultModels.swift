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
}

struct VaultManifest: Codable {
    var version: Int
    var createdAt: Int64
    var folders: [VaultFolder]
    var items: [ManifestItem]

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
    }
}