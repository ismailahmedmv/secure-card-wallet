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

## iPad and Mac

- **iPad**: the app is universal. On regular width (iPad full screen, larger Split View panes, Mac) the tabs become a collapsible sidebar and each list shows the selected item beside it. Compact width (iPhone, narrow iPad multitasking) keeps the phone navigation.
- **Mac**: shipped as **Designed for iPad**, the same iOS binary on Apple silicon Macs, not Mac Catalyst. It needs no separate build, provisioning profile or App Store record, and NFC and VisionKit's live scanner stay compiled in and are simply reported unavailable at runtime. Mac availability is the "iPhone and iPad Apps on Apple Silicon Macs" setting in App Store Connect, Pricing and Availability.
- **Hardware**: `DeviceCapabilities` (`Platform.swift`) gates NFC ("Tap card", iPhone only) and live camera scanning. Where they're missing, the editor offers "Photo" and says why. Biometric labels follow the sensor (Face ID, Touch ID, Optic ID) and the toggle hides when there is none. Keychain items use the data-protection keychain on every platform. PIN pad digits accept a hardware keyboard.
- **CI**: the iOS job also runs the unit tests and `AdaptiveLayoutTests` on the newest iPad simulator, and a `mac` job compiles for the Designed for iPad destination.
