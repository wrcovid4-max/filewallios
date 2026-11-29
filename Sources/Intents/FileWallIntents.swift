import AppIntents
import Foundation

struct SearchFileWallIntent: AppIntent {
    static let title: LocalizedStringResource = "Search FileWall"
    static let description = IntentDescription("Search your unlocked FileWall files.")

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
    static let title: LocalizedStringResource = "Open FileWall Converter"
    static let description = IntentDescription("Open the FileWall file converter.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "filewall://convert")!))
    }
}

struct OpenFileWallSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open FileWall Settings"
    static let description = IntentDescription("Open FileWall settings.")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "filewall://settings")!))
    }
}

struct FileWallShortcuts: @preconcurrency AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(intent: SearchFileWallIntent(), phrases: ["Search in FileWall", "Find a file in FileWall"], shortTitle: "Search", systemImageName: "magnifyingglass"),
            AppShortcut(intent: OpenFileWallConvertIntent(), phrases: ["Convert a file with FileWall"], shortTitle: "Convert", systemImageName: "doc.badge.gearshape"),
            AppShortcut(intent: OpenFileWallSettingsIntent(), phrases: ["Open FileWall settings"], shortTitle: "Settings", systemImageName: "gearshape")
        ]
    }
}
