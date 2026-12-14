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

- Everything CI runs: `scripts/test.sh` (Android anywhere; iOS too when run on a Mac). Pass `android`, `ios`, `ios-unit` or `ios-ui` to run one part.
- Release files: `scripts/release.sh android` (signed `.aab`) or `scripts/release.sh ios` (archive and upload to TestFlight with the App Store Connect API key).
- Live Firebase tests (`LiveCloudTests`) only run with `TEST_RUNNER_SCW_LIVE=1`.

See [MAINTENANCE.md](MAINTENANCE.md) for the yearly store update.

## CI

`.github/workflows/ci.yml` runs on every pull request, on pushes to `main`, and once a month (to catch runner and toolchain changes early). It calls `scripts/test.sh`:

- **Android unit tests**: `./gradlew testDebugUnitTest` on Ubuntu.
- **iOS unit tests** and **iOS UI tests**: XcodeGen, then `xcodebuild test` on the newest iPhone simulator of a macOS 26 runner, signed ad hoc (no Apple account needed). Live Firebase tests are skipped.
