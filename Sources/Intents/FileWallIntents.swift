import AppIntents
import Foundation

struct SearchFileWallIntent: AppIntent {
    static var title: LocalizedStringResource = "Search FileWall"
    static var description = IntentDescription("Search your unlocked FileWall files.")

    @Parameter(title: "Search query", description: "A name or part of a file name.")
    var query: String

    func perform() async throws -> some IntentResult & OpensIntent {
        var components = URLComponents()
        components.scheme = "filewall"
        components.host = "search"
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components.url else {
            throw NSError(domain: "FileWallIntent", code: 1)
        }
        return .result(opensIntent: OpenURLIntent(url))
    }
}

struct OpenFileWallConvertIntent: AppIntent {
    static var title: LocalizedStringResource = "Open FileWall Converter"
    static var description = IntentDescription("Open the FileWall file converter.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "filewall://convert")!))
    }
}

struct OpenFileWallSettingsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open FileWall Settings"
    static var description = IntentDescription("Open FileWall settings.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "filewall://settings")!))
    }
}

struct FileWallShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(intent: SearchFileWallIntent(), phrases: ["Search in FileWall", "Find a file in FileWall"], shortTitle: "Search", systemImageName: "magnifyingglass"),
            AppShortcut(intent: OpenFileWallConvertIntent(), phrases: ["Convert a file with FileWall"], shortTitle: "Convert", systemImageName: "doc.badge.gearshape"),
            AppShortcut(intent: OpenFileWallSettingsIntent(), phrases: ["Open FileWall settings"], shortTitle: "Settings", systemImageName: "gearshape")
        ]
    }
}
