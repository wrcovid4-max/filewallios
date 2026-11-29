# FileWall platform parity tracker

Android reference: `wrcovid4-max/filewallAS`, branch `main`.
Apple target: this repository, branch `main`.

| Area | Android reference | iOS status |
|---|---|---|
| Import / encrypted local storage | SAF + Keystore AES-CTR/HMAC | Initial AES-GCM chunk store implemented; format intentionally local-only |
| Search / sort / grid-list | Yes | Implemented with persistent preferences |
| Bulk file operations | Select multiple; hide/unhide, archive/unarchive, move, trash, restore and permanently delete | Implemented in grid and list views; simulator build passed |
| Folders | Create, rename, colour, delete, move items | Create, rename, hide, delete, folder navigation and move items; 8 preset colours supported; deleting a folder permanently removes live files but keeps archived/trash items; folder tombstones preserved |
| Hidden vault | PIN, optional biometrics, lockout | Keychain PBKDF2 verifier, 4-digit PIN gate, exponential lockout, Face ID / Touch ID gate; needs device verification |
| Archive / Recently Deleted | Yes, 30-day purge | Archive, restore, permanent delete and automatic 30-day trash purge implemented |
| Portable backup | .fwvault v1/v2 | Implemented: PBKDF2-SHA256 + AES-256-CTR + ciphertext HMAC, ZIPFoundation ZIP, v1 defaults + v2 lifecycle metadata; simulator build passed, Android fixture-level compatibility test pending; no shared binary test fixture has been run yet |
| Google Drive appDataFolder | Yes | Native OAuth PKCE, Keychain refresh token, managed cloud key, appDataFolder backup/restore and streaming archive upload/download; OAuth credentials must be configured |
| Firebase sync | Firebase Auth + Firestore + Storage | Manual REST sync, Google access-token → Firebase Auth, Keychain refresh token, file/folder metadata, PBKDF2/AES-GCM portable payloads, persisted file-deletion tombstones and metadata-only sync; real-account interop not yet tested; Android currently physically removes folder rows and does not honor the iOS folder tombstone field, so cross-platform folder-delete convergence still needs a coordinated Android schema update |
| Thumbnails | Yes | Persistent on-demand image/PDF/video JPEG cache in the app cache directory, protected with complete file protection and excluded from device backup |
| PDF / media viewer | PDF, image, audio and video viewers | Native Quick Look preview with protected temporary plaintext cache and share action; simulator build passed |
| Conversion | Text, Word, PowerPoint and text-based files → TXT/PDF | On-device TXT/PDF conversion for TXT, MD, CSV, LOG, JSON, XML, HTML, DOCX and PPTX; simulator build passed |
| AI document suggestions | Gemini questions generated from a document; Ask AI chat | Implemented for text PDFs and plain-text files; API key stored in Keychain; explicit consent before sending text; full conversational chat is still pending |
| Wear OS | Read-only companion | Native watchOS companion target is still pending; not marked complete |
| Settings sync | Theme, grid, sort, preview preferences | AppStorage preferences + shared Firestore `meta/settings` last-write-wins sync; real-account test pending |
| App Intents / shortcuts | Search, Convert, Settings launcher shortcuts | iOS App Intents and Siri Shortcuts for Search, Convert and Settings; URL routing and App Shortcut phrases validated by simulator build |
| Localization | English, Urdu, Punjabi, Arabic, Persian, Spanish and Chinese | English and Urdu string catalogs added for core vault/settings flows; broader screen coverage and language QA pending |

A feature is only marked complete after implementation and a successful build/test on the target platform.
