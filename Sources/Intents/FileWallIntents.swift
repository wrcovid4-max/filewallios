import AppIntents
import Foundation
import UIKit

struct SearchFileWallIntent: AppIntent {
    static let title: LocalizedStringResource = "Search FileWall"
    static let description = IntentDescription("Search your unlocked FileWall files.")

    @Parameter(title: "Search query", description: "A name or part of a file name.")
    var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        var components = URLComponents()
        components.scheme = "filewall"
        components.host = "search"
        components.queryItems = [URLQueryItem(name: "query", value: query)]
        guard let url = components.url else { throw NSError(domain: "FileWallIntent", code: 1) }
        await UIApplication.shared.open(url)
        return .result()
    }
}

struct OpenFileWallConvertIntent: AppIntent {
    static let title: LocalizedStringResource = "Open FileWall Converter"
    static let description = IntentDescription("Open the FileWall file converter.")

    @MainActor
    func perform() async throws -> some IntentResult {
        await UIApplication.shared.open(URL(string: "filewall://convert")!)
        return .result()
    }
}

struct OpenFileWallSettingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open FileWall Settings"
    static let description = IntentDescription("Open FileWall settings.")

    @MainActor
    func perform() async throws -> some IntentResult {
        await UIApplication.shared.open(URL(string: "filewall://settings")!)
        return .result()
    }
}

struct FileWallShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SearchFileWallIntent(), phrases: ["Search in \(.applicationName)", "Find a file in \(.applicationName)"], shortTitle: "Search", systemImageName: "magnifyingglass")
        AppShortcut(intent: OpenFileWallConvertIntent(), phrases: ["Convert a file with \(.applicationName)"], shortTitle: "Convert", systemImageName: "doc.badge.gearshape")
        AppShortcut(intent: OpenFileWallSettingsIntent(), phrases: ["Open \(.applicationName) settings"], shortTitle: "Settings", systemImageName: "gearshape")
        AppShortcut(intent: LockFileWallIntent(), phrases: ["Turn on the lock in \(.applicationName)"], shortTitle: "Lock FileWall", systemImageName: "lock")
        AppShortcut(intent: FileDetailsIntent(), phrases: ["File details in \(.applicationName)"], shortTitle: "File details", systemImageName: "doc.text.magnifyingglass")
    }
}
