import AppIntents
import Foundation

struct FileEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "File"
    static let defaultQuery = FileEntityQuery()
    let id: String
    let kind: String
    let size: String
    let added: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)", subtitle: "\(kind)") }
}

/// Reads the same names-and-sizes list the Watch gets; nothing while app lock is on.
struct FileEntityQuery: EntityStringQuery {
    private func all() -> [FileEntity] {
        guard !UserDefaults.standard.bool(forKey: "appLock") else { return [] }
        let list = UserDefaults.standard.array(forKey: "filewall.bios") as? [[String: String]] ?? []
        return list.map { FileEntity(id: $0["name"] ?? "", kind: $0["type"] ?? "", size: $0["size"] ?? "", added: $0["added"] ?? "") }
    }
    func entities(for identifiers: [String]) async throws -> [FileEntity] { all().filter { identifiers.contains($0.id) } }
    func entities(matching string: String) async throws -> [FileEntity] { all().filter { $0.id.localizedCaseInsensitiveContains(string) } }
    func suggestedEntities() async throws -> [FileEntity] { all() }
}

struct FileDetailsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get file details"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "File") var file: FileEntity
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(file.id): \(file.kind), \(file.size), added \(file.added).")
    }
}
