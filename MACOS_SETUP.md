# FileWall — Mac setup & verification

This project is kept in Git. Use the existing development branch; do not create a second branch for routine parity work.

- Branch: claude/filewall-apple-platforms-bgnpui
- Toolchain: Xcode 14.2 / Swift 5.7.2 / iOS 16 / watchOS 9.
- Host: macOS 12.5 or later (Xcode 14.2 requirement).
- Targets now included: iOS/iPadOS app and watchOS companion app.
- Packages: local FileWallKit plus the shared LanguageKit submodule.

## 1. Clone the complete repository

The language selector is a Git submodule, so initialise it during clone:

    git clone --recurse-submodules https://github.com/wrcovid4-max/filewallios.git
    cd filewallios
    git checkout claude/filewall-apple-platforms-bgnpui
    git submodule update --init --recursive

If the repository is already cloned:

    git submodule update --init --recursive

## 2. Verify the crypto and storage foundation

Point the command-line tools at Xcode 14.2:

    sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
    sudo xcodebuild -license accept
    swift --version

Run the package tests:

    cd FileWallKit
    swift test
    cd ..

The Secure Enclave tests may skip on a simulator or a host without the required signing entitlements. The chunked-cipher, portable-archive, lifecycle and query tests should pass.

## 3. Open the Xcode project

Open FileWall.xcodeproj at the repository root. The project now contains:

- FileWall — iPhone and iPad app target, iOS 16.0 minimum.
- FileWallWatch — Apple Watch companion target, watchOS 9.0 minimum, embedded in the iOS app.
- FileWallKit — local crypto/storage package linked to both targets.
- LanguageKit and LanguageKitUI — shared language selector packages linked to the iOS app.
- App source files, App Intents source files, legacy .strings localizations, Info.plist and entitlements.

The app target uses legacy .strings resources generated from the String Catalog so it remains compatible with Xcode 14.2. The .xcstrings source file is retained as the translation source but is not a build resource in this Xcode 14.2 project.

## 4. Signing and capabilities

The checked-in entitlements use these identifiers:

- App Group: group.com.filewall.shared
- Keychain access group: $(AppIdentifierPrefix)com.filewall.shared

In Xcode, select the FileWall target → Signing & Capabilities. Choose your Apple Developer team and enable the matching App Groups and Keychain Sharing capabilities for the app. The identifiers must match the entitlements and FileWall/Services/AppEnvironment.swift.

The Watch target must be signed by the same team. A simulator build can be used to catch source/build-setting errors before device signing is configured.

## 5. Google and Firebase configuration

The iOS OAuth client ID and callback URL scheme are included in GoogleConfig.swift and FileWall/Info.plist. The iOS OAuth client must remain registered under the same Google Cloud project as Android so both apps share the same Drive appDataFolder.

Firebase configuration points at the same FileWall project as Android. The Firebase rules and Storage rules remain the security boundary; do not treat the client-side identifiers as secrets.

## 6. Build and run

- Select the FileWall scheme and an iOS 16+ simulator, then press ⌘B and ⌘R.
- Select the FileWallWatch scheme with a watchOS 9+ simulator to build the companion separately.
- To test the paired experience, run the iPhone and Watch simulators as a paired device set.

The first real Xcode build is still required. This environment cannot run Xcode or sign Apple targets, so the generated project and source wiring have not been compiler-verified here. Fix any exact compiler diagnostics on this same branch.

## 7. What is implemented vs. still outstanding

| Area | Current state |
|---|---|
| Encrypted vault, chunked AES-GCM, Secure Enclave key wrapping | FileWallKit source and unit tests |
| .fwvault portable archive | Cross-platform codec implemented; must stay byte-compatible with Android |
| iOS/iPadOS vault UI, folders, hidden side, Archive, Recently Deleted | Source implemented |
| Search, sorting, grid/list, density controls | Source implemented |
| PDF/document preview, conversion, ZIP extraction, markup | Source implemented; device testing remains |
| Ask AI, chat history, speech input | Source implemented; runtime/API testing remains |
| Firebase cloud sync | Source implemented against Android's shared data model |
| Google Drive backup/restore | Source implemented against shared .fwvault format |
| Apple Watch viewfinder | Source and Xcode target wired; paired-device testing remains |
| Android launcher shortcut parity | iOS App Intents exist; full quick-action/App Shortcuts coverage remains to verify |
| Spotlight indexing and widgets | Not yet implemented |
| Remaining App Intents beyond the current first slice | Not yet implemented |
| Encrypted random-access video playback | Needs verification/implementation against Android streaming behaviour |

## Platform differences that must not be faked

- iOS cannot use Android's FLAG_SECURE; FileWall obscures the app switcher and screen recording and warns after a screenshot.
- iOS apps cannot enumerate arbitrary removable USB/SD storage devices the way Android can. The iOS app should report its own storage and use the Files picker for external locations, not claim system-wide drive access.
- The iOS hidden-vault gate uses Face ID/Touch ID with device-passcode fallback. Android's custom PIN screen is not copied as a fake iOS passcode.
- The iOS and Android on-device encrypted blob formats differ by design. The portable .fwvault archive and Firebase sync protocol are the cross-platform interoperability contracts.

## Standing constraints

- Keep using Xcode 14.2 / Swift 5.7.2 / iOS 16 / watchOS 9 for this branch.
- Do not introduce SwiftData, @Observable, Swift 6-only syntax, or dependencies that require a newer Xcode.
- Xcode 14.2 cannot build visionOS and cannot produce App Store/TestFlight-submittable builds under Apple's current SDK requirement. Development and registered-device sideloading remain possible.
