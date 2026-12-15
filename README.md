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

## Crash reports, release checks, remote switches

- Crash reporting uses Sentry, with strict privacy settings. See "Crash reporting" in `RELEASE-CHECKS.md`.
- Before every major release, run the checks in `RELEASE-CHECKS.md` (`scripts/check.sh`, `scripts/store-health.py`).
- `site/public/switches.json` can turn sync or sharing off for everyone without a new build.
- What the stores are told about data: `docs/STORE-PRIVACY.md`.
