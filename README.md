# Secure Card Wallet

Native vault for bank cards, loyalty cards, passwords and notes, with end-to-end encrypted sync, backup and sharing.

| Folder | Contents |
|---|---|
| `iOS/` | SwiftUI app (iOS 26+). XcodeGen `project.yml`, unit tests and UI tests. |
| `Android/` | Kotlin + Jetpack Compose app with JVM unit tests. |
| `firebase/` | Firestore rules and protocol check scripts. |
| `site/` | Firebase Hosting site (privacy, support, account deletion). |
| `SHARING.md` | Card sharing protocol. iOS and Android must stay byte-compatible. |

## Local setup

These files are kept out of git and must be placed by hand:

- `iOS/SecureCardWallet/GoogleService-Info.plist` (Firebase iOS app config). Without it the app builds, but sign-in and sync are off.
- `Android/keystore.properties` and the upload keystore it points to (release signing only).

## Build and test

- iOS: `cd iOS && xcodegen generate && xcodebuild test -project SecureCardWallet.xcodeproj -scheme SecureCardWallet -destination 'platform=iOS Simulator,name=iPhone 17'`
- Android: `cd Android && ./gradlew testDebugUnitTest` (add `bundleRelease` for a signed bundle).
- Live Firebase tests (`LiveCloudTests`) only run with `TEST_RUNNER_SCW_LIVE=1`.

## CI

`.github/workflows/ci.yml` runs on every pull request and on pushes to `main`:

- **Android unit tests**: `./gradlew testDebugUnitTest` on Ubuntu.
- **iOS unit tests** and **iOS UI tests**: XcodeGen, then `xcodebuild test` on the newest iPhone simulator of a macOS 26 runner, signed ad hoc (no Apple account needed). Live Firebase tests are skipped.
