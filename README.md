# FileWall iOS / iPadOS

Native SwiftUI implementation for iPhone and iPad.

## Toolchain
- Target toolchain: Xcode 27.2 stable / Swift 6.4 language mode
- Current hosted CI runner: Xcode 26.6 / Swift 6.3.3; latest-toolchain CI validation is still pending
- iOS/iPadOS 17 minimum deployment target
- Xcode 27.3 beta is not the production baseline.

## Open
Open `FileWall.xcodeproj` in Xcode and select the FileWall scheme.

## Current implementation foundation
- Native iPhone/iPad adaptive NavigationSplitView interface
- Import via Files document picker
- Local file encryption using independently authenticated AES-256-GCM chunks
- Device-bound key stored in Keychain
- Metadata persistence, search, sorting, grid/list, folders foundation
- Hidden, Archive, Recently Deleted states

## Cross-platform compatibility
The local on-device blob format is intentionally platform-specific. Portable exports and Google Drive backup must use the exact `.fwvault` format in the Android repository's `BACKUP_FORMAT.md` (PBKDF2-HMAC-SHA256 + AES-256-CTR + HMAC-SHA256 + ZIP). Do not substitute this local AES-GCM format for the portable archive.

## Remaining parity work
This is the first application foundation, not a claim of completed parity. Still to implement and verify: Android-compatible `.fwvault` import/export, Google Drive appDataFolder sync, Firebase sync, passcode/biometric lockout and hidden-vault gating, PDF/media/document viewers, PPTX preview, conversion, thumbnail caching, multi-select and bulk actions, localization, shortcuts/App Intents, Spotlight, background lock/wipe, and automated cross-platform fixture tests.

The app requires Xcode 27.2 / macOS Tahoe 26.6 or later to build. The linked developer environment must perform an iOS simulator build before this commit can be called build-verified.


## Cloud services setup

- Google Drive: see `IOS_GOOGLE_SETUP.md` for the iOS OAuth client and shared `appDataFolder` configuration.
- Firebase: see `IOS_FIREBASE_SYNC.md` for same-project Google authentication, Firestore metadata and encrypted Storage sync.
- The OAuth client ID and reversed client ID still need to be registered for bundle ID `com.filewall.ios` in the existing Google Cloud project. Until then, local backups remain available.
