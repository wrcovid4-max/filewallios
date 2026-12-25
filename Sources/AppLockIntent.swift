import AppIntents
import Foundation

struct LockFileWallIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn on FileWall lock"
    static let description = IntentDescription("Require Face ID or the passcode to open FileWall.")
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(true, forKey: "appLock")
        return .result()
    }
}
