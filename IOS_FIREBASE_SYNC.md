# iOS Firebase Cloud Sync

This client uses the existing FileWall Firebase project configuration already present in the Android repository. It uses Firebase Authentication, Firestore REST and Firebase Storage REST; no Firebase iOS SDK is required.

## Authentication setup

- Register the iOS bundle ID `com.filewall.ios` as an iOS OAuth client in the **same Firebase / Google Cloud project** used by Android.
- Set `GOOGLE_OAUTH_CLIENT_ID` and `GOOGLE_OAUTH_REVERSED_CLIENT_ID` in the Xcode target Build Settings, as described in `IOS_GOOGLE_SETUP.md`.
- Google OAuth returns an access token. The app exchanges it with Firebase Identity Toolkit and keeps the Firebase refresh token in the device-only Keychain.
- The project ID, Storage bucket and Firebase API key are already sourced from Android's current `firebase.xml` configuration and placed in this target's Info.plist. Keep the iOS client registered in that same project.

## Sync encryption and data

- Metadata uses the Android Firestore schema: `users/{uid}/files/{id}` and `users/{uid}/folders/{id}`.
- File bytes use the Android-compatible envelope `[salt 16][GCM nonce 12][ciphertext][tag 16]`, PBKDF2-HMAC-SHA256 at 210,000 iterations, and AES-256-GCM.
- The sync passphrase is separate from the hidden-vault PIN and the local `.fwvault` export passphrase. It is stored in the device-only Keychain after the user enters it.
- Each device decrypts portable sync bytes and re-encrypts them with its own local Keychain-backed vault key. A device's local ciphertext is never uploaded as-is.
- Without a sync passphrase, metadata can sync but file contents remain metadata-only until the passphrase is set on that device.
- The current manual sync implementation caps each file at 200 MiB to avoid loading very large GCM payloads into memory.

## Important distinction

Google Drive backup and Firebase Cloud Sync are separate Android features and are both exposed in the iOS Backup & Restore screen. Drive uses the `appDataFolder` archive plus managed key. Firebase sync uses Firestore metadata and Storage objects encrypted per file with the sync passphrase.

The first implementation is a manual sync pass. Background scheduling, realtime listeners, tombstone cleanup and end-to-end Android/iOS account tests remain follow-up work. Cosmetic settings now sync through the shared `users/{uid}/meta/settings` document. Do not treat Firebase sync as production-verified until a real account test succeeds on both platforms.
