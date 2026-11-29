# FileWall iOS / iPadOS

Native SwiftUI implementation for iPhone and iPad.

## Toolchain
- Target toolchain: Xcode 27.2 stable / Swift 6.4 language mode
- Current hosted CI runner: Xcode 26.6 / Swift 6.3.3; latest-toolchain CI validation is still pending
- iOS/iPadOS 17 minimum deployment target

## Open
Open `FileWall.xcodeproj` in Xcode and select the FileWall scheme.

## Implemented
- Adaptive iPhone/iPad NavigationSplitView interface
- Files import, encrypted local AES-256-GCM storage and Keychain-managed device key
- Search, sorting, grid/list layouts, folders, folder colours and bulk file operations
- Hidden vault gate, biometric unlock, Archive and Recently Deleted lifecycle
- Portable `.fwvault` archive using the Android wire format: PBKDF2-HMAC-SHA256, AES-256-CTR, HMAC-SHA256 and ZIP
- Google Drive appDataFolder backup and restore
- Firebase Auth, Firestore metadata and encrypted Storage sync
- PDF/media previews, persistent protected thumbnails and on-device TXT/PDF conversion
- App Intents / Shortcuts for Search, Convert and Settings
- Initial English and Urdu localization
- Gemini document-question suggestions for text-based PDFs and plain-text files, with explicit consent and a Keychain-stored API key

## Cross-platform compatibility
The local on-device blob format is intentionally platform-specific. Portable exports and Google Drive backup use the exact `.fwvault` format in the Android repository's `BACKUP_FORMAT.md`. Do not substitute the local AES-GCM format for the portable archive.

## Remaining parity and validation
- Native Apple Watch companion app and watchOS target
- Full conversational Ask AI experience (the document-question suggestion feature is implemented separately)
- Full English/Urdu translation coverage and QA
- Automated Android-to-iOS and iOS-to-Android binary backup fixtures
- Real-account Firebase and Google Drive interoperability tests
- Coordinated Android/iOS folder deletion semantics (Android currently does not carry the iOS folder tombstone field)
- Persistent thumbnail cache and additional device-level testing
- CI validation on the requested Xcode 27.2 / Swift 6.4 toolchain

## Cloud services setup
- Google Drive: see `IOS_GOOGLE_SETUP.md` for the iOS OAuth client and shared `appDataFolder` configuration.
- Firebase: see `IOS_FIREBASE_SYNC.md` for same-project Google authentication, Firestore metadata and encrypted Storage sync.
- The Google iOS OAuth client ID and reversed client ID must be registered for bundle ID `com.filewall.ios` in the same Google Cloud project used by Android.
- Add a Gemini API key inside FileWall Settings to enable document suggestions. The key is stored in the iOS Keychain and is not committed to the repository.
