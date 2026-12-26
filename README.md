# Secure Card Wallet

Native vault for bank cards, loyalty cards, passwords and notes, with end-to-end encrypted sync, backup and sharing.

| Folder | Contents |
|---|---|
| `iOS/` | SwiftUI app (iOS 26+). XcodeGen `project.yml`, unit tests and UI tests. |
| `Android/` | Kotlin + Jetpack Compose app. |
| `Windows/` | Compose Desktop (Kotlin) app for Windows. See its [README](Windows/README.md). |
| `shared/` | Vault logic, sync, sharing, backup and most screens for Android and Windows, with their JVM unit tests. Both apps compile these files. |
| `firebase/` | Firestore rules and protocol check scripts. |
| `site/` | Firebase Hosting site (privacy, support, account deletion). |
| `SHARING.md` | Card sharing protocol. iOS and Android must stay byte-compatible. |

## Local setup

These files are kept out of git and must be placed by hand:

- `iOS/SecureCardWallet/GoogleService-Info.plist` (Firebase iOS app config). Without it the app builds, but sign-in and sync are off.
- `Android/keystore.properties` and the upload keystore it points to (release signing only).

## Build and test

- Every test: `scripts/test.sh` (Android anywhere; iOS too when run on a Mac). Pass `android`, `ios`, `ios-unit` or `ios-ui` to run one part.
- Windows: see [Windows/README.md](Windows/README.md). A change in `shared/` needs both the Android and the Windows tests.
- Release files: `scripts/release.sh android` (signed `.aab`) or `scripts/release.sh ios` (archive and upload to TestFlight with the App Store Connect API key).
- Live Firebase tests (`LiveCloudTests`) only run with `TEST_RUNNER_SCW_LIVE=1`.

See [MAINTENANCE.md](MAINTENANCE.md) for the yearly store update.

## CI

The Tests workflow (`.github/workflows/ci.yml`) runs the Android, iPhone and Windows tests on GitHub's standard machines. Start it by hand: Actions, Tests, Run workflow. It skips its jobs while the repository is private, so it can't use up paid minutes. The Windows package workflow (`windows.yml`) works the same way.

## Crash reports, release checks, remote switches

- Crash reporting uses Sentry, with strict privacy settings. See "Crash reporting" in `RELEASE-CHECKS.md`.
- Before every major release, run the checks in `RELEASE-CHECKS.md` (`scripts/check.sh`, `scripts/store-health.py`).
- `site/public/switches.json` can turn sync or sharing off for everyone without a new build.
- What the stores are told about data: `docs/STORE-PRIVACY.md`.
