# Google Drive Backup & Sync setup

FileWall's iOS client uses native Google OAuth with PKCE and the Drive `appDataFolder` API. It uses no Google SDK and stores the refresh token in the device-only Keychain.

## One-time Google Cloud setup

1. Open the **same Google Cloud project that owns the Android FileWall Drive OAuth client**. The Android repository contains historical setup notes referring to more than one project name; verify the project ID in Google Cloud Console before creating credentials.
2. Enable the Google Drive API.
3. Create an OAuth client ID with application type **iOS** and bundle ID **com.filewall.ios**.
4. Copy the iOS client ID and its reversed client ID. The reversed value is the URL scheme, normally beginning `com.googleusercontent.apps.`.
5. Add the Google account to OAuth consent-screen test users if the app remains in Testing.

## Configure Xcode

In `FileWall.xcodeproj`, select the FileWall target → Build Settings → User-Defined and set:

- `GOOGLE_OAUTH_CLIENT_ID` = the iOS OAuth client ID
- `GOOGLE_OAUTH_REVERSED_CLIENT_ID` = the reversed client ID

The Info.plist URL callback scheme is already wired to the second setting. Do not use the Android client ID or the web client ID here.

## Shared backup format

The iOS app stores `filewall-backup.key` and `filewall-backup.fwvault` in the private Drive `appDataFolder`, matching Android's `DriveBackup.kt`. Both platforms must use OAuth clients in the same Google Cloud project or they will see separate app-private folders.

The managed key sits beside the encrypted archive. This is intentionally as safe as the Google account: anyone who can access that account's appDataFolder can restore the backup. Google receives the encrypted archive and the opaque key file, not the plaintext vault.

If the OAuth client has not been registered/configured, the Drive controls remain unavailable and local .fwvault export/import continues to work.
