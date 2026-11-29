# FileWall platform parity tracker

Android reference: `wrcovid4-max/filewallAS`, branch `main`.
Apple target: this repository, branch `main`.

| Area | Android reference | iOS status |
|---|---|---|
| Import / encrypted local storage | SAF + Keystore AES-CTR/HMAC | Initial AES-GCM chunk store implemented; format intentionally local-only |
| Search / sort / grid-list | Yes | Initial UI implemented |
| Folders | Rename, colour, delete | Create-only foundation; remaining actions pending |
| Hidden vault | PIN, optional biometrics, lockout | UI state only; secure gate pending |
| Archive / Recently Deleted | Yes, 30-day purge | State actions present; purge policy pending |
| Portable backup | .fwvault v1/v2 | Not implemented |
| Google Drive appDataFolder | Yes | Not implemented |
| Firebase sync | Yes | Not implemented |
| PDF / media viewer | Yes | Not implemented |
| Conversion | Yes | Not implemented |
| AI document suggestions | Gemini | Not implemented |
| Wear OS | Read-only companion | No Apple Watch implementation yet |
| App Intents / shortcuts | Android launcher shortcuts | Not implemented |
| Localization | Multiple languages | Not implemented |

A feature is only marked complete after implementation and a successful build/test on the target platform.
