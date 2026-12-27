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

- Every test: `scripts/test.sh` (Android anywhere; iOS too when run on a Mac). Pass `android`, `ios`, `ios-unit`, `ios-ui`, `ipad` or `mac` to run one part.
- The full test before a release, using the whole app like a person would: `scripts/full-test.sh` (see `RELEASE-CHECKS.md`).
- Windows: see [Windows/README.md](Windows/README.md). A change in `shared/` needs both the Android and the Windows tests.
- A release to our own testers, on every platform: Actions, Release, Run workflow, or `scripts/release.sh start 1.2.0` (see `RELEASE-CHECKS.md`).
- Release files: `scripts/release.sh android` (signed `.aab`) or `scripts/release.sh ios` (archive and upload to TestFlight with the App Store Connect API key).
- Live Firebase tests (`LiveCloudTests`) only run with `TEST_RUNNER_SCW_LIVE=1`.

See [MAINTENANCE.md](MAINTENANCE.md) for the yearly store update.

## CI

The Tests workflow (`.github/workflows/ci.yml`) runs the Android, iPhone, iPad and Windows tests and a Mac build on GitHub's standard machines. Start it by hand: Actions, Tests, Run workflow. It skips its jobs while the repository is private, so it can't use up paid minutes. The Windows package workflow (`windows.yml`) works the same way. The TestFlight workflow (`testflight.yml`) runs the Apple tests, then signs and uploads the app to TestFlight if they pass. The Google Play testing workflow (`play-testing.yml`) does the same for Android, to Google Play's internal testing track only. See [MAINTENANCE.md](MAINTENANCE.md).

## Crash reports, release checks, remote switches

- Crash reporting uses Sentry, with strict privacy settings. See "Crash reporting" in `RELEASE-CHECKS.md`.
- Every release follows the steps in `RELEASE-CHECKS.md`: scans, an independent [security review](docs/SECURITY-REVIEW.md), and [checks after the release](docs/AFTER-RELEASE.md).
- The Security scans workflow (`security.yml`) looks for leaked keys and library holes on every pull request, by itself.
- `site/public/switches.json` can turn sync or sharing off for everyone without a new build.
- What the stores are told about data: `docs/STORE-PRIVACY.md`.

## iPad and Mac

- **iPad**: the app is universal. On regular width (iPad full screen, larger Split View panes, Mac) the tabs become a collapsible sidebar and each list shows the selected item beside it. Compact width (iPhone, narrow iPad multitasking) keeps the phone navigation.
- **Mac**: shipped as **Designed for iPad**, the same iOS binary on Apple silicon Macs, not Mac Catalyst. It needs no separate build, provisioning profile or App Store record, and NFC and VisionKit's live scanner stay compiled in and are simply reported unavailable at runtime. Mac availability is the "iPhone and iPad Apps on Apple Silicon Macs" setting in App Store Connect, Pricing and Availability.
- **Hardware**: `DeviceCapabilities` (`Platform.swift`) gates NFC ("Tap card", iPhone only) and live camera scanning. Where they're missing, the editor offers "Photo" and says why. Biometric labels follow the sensor (Face ID, Touch ID, Optic ID) and the toggle hides when there is none. Keychain items use the data-protection keychain on every platform. PIN pad digits accept a hardware keyboard.
- **Tests**: `scripts/test.sh ipad` runs the unit tests and `AdaptiveLayoutTests` on the newest iPad simulator. `scripts/test.sh mac` compiles the app for the Designed for iPad destination. The Tests workflow does both.
