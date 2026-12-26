# Maintenance

Secure Card Wallet is built to need about one short session a year. This page says what that session is, and what to keep an eye on between sessions.

## Why it needs so little

- **No Firebase or Google SDKs for data.** Both apps talk to Firebase Auth, Firestore and Google Drive over plain REST, so SDK deprecations don't break them.
- **Few dependencies, all pinned.** Android versions are written out in `Android/app/build.gradle.kts` and `Android/build.gradle.kts` (no `+` ranges). iOS has one package, Google Sign-In, pinned with `exactVersion` in `iOS/project.yml`.
- **No paid services, servers or expiring keys.** Firebase is on the free Spark plan. The site is on Firebase Hosting under the free `web.app` domain, so there's no domain to renew. The Firebase web API key doesn't expire.
- **Stores do the signing and updating.** Play App Signing, App Store and (later) the Microsoft Store sign what users install, so there are no code-signing certificates to renew.
- **One Apple binary covers iPhone, iPad and Mac.** Mac ships as "Designed for iPad" (the same build on Apple silicon Macs), not Mac Catalyst, so there's no separate Mac target to keep up.
- **Tests run on GitHub's free machines.** The Tests workflow runs `scripts/test.sh` for Android, iPhone, iPad and Mac. It starts only by hand, and only while the repository is public, because standard machines are free then.

## Yearly checklist

| When | What | Why |
|---|---|---|
| Before the membership date | Renew the Apple Developer Program (USD 99/year) | If it lapses, the iOS and Mac app leave the App Store. |
| Each spring (Apple's deadline was 28 April in 2026) | Update Xcode on the release computer, move the Tests workflow to the newest macOS machine and run it, bump the build number, run `scripts/release.sh ios` | Apple only accepts uploads built with the latest SDK. |
| Before 31 August | Raise `compileSdk`/`targetSdk` by one in `Android/app/build.gradle.kts`, update Android tooling, run `scripts/release.sh android` | Play hides apps that target an old Android version from new users. (API 36 was due in 2026; expect 37 in 2027.) |
| Any time a store emails | Answer policy, Data safety or App Privacy questions | Unanswered notices can get the app pulled. |
| Once a year | Sign in to Play Console, App Store Connect and Firebase console | Google can close Play accounts that look abandoned. Check that nothing is waiting. |

Doing the Android and iOS updates together, once a year (for example in March), meets both deadlines.

## The yearly update, step by step

1. **Update tools.** Install the newest stable Xcode on the Mac. In `Android/`, update the Gradle wrapper (`./gradlew wrapper --gradle-version <latest>`) and the plugin versions in `Android/build.gradle.kts` to the newest stable releases that support the new target SDK.
2. **Update libraries, on purpose.** Bump each version in `Android/app/build.gradle.kts` and `Windows/build.gradle.kts` to its newest stable release (both compile `shared/`, so keep Kotlin and Compose in step), and Google Sign-In's `exactVersion` in `iOS/project.yml`. Skip any that need code changes unless the old one stops working.
3. **Raise the targets.** Android: `compileSdk` and `targetSdk`. Read Google's "behavior changes" page for that Android version first.
4. **Bump versions.** Android: `versionCode` +1 and `versionName`. iOS: `CURRENT_PROJECT_VERSION` +1 (and `MARKETING_VERSION` if it's a new release).
5. **Test.** On GitHub, open Actions, choose Tests, then Run workflow. `scripts/test.sh` runs the same tests on a computer.
   For Windows, run the Windows package workflow, which tests first.
6. **Build and upload.** `scripts/release.sh android` makes the signed `.aab`. `scripts/release.sh ios` archives and uploads to TestFlight with the App Store Connect API key.
7. **Release.** Internal testing first, then production, in Play Console and App Store Connect.

## Keeping iOS package versions exact

Google Sign-In is pinned, but the small packages it pulls in still follow version ranges. The first time `scripts/test.sh ios` runs on a Mac without an `iOS/Package.resolved`, it saves one. Commit that file to lock those versions too. After that, the script copies it into the generated project before each build. When you bump Google Sign-In, delete the file, run the tests and commit the new one.

## Every few years

- Raise the minimum OS (`minSdk` in Android, `deploymentTarget` in `iOS/project.yml`) when the stores or libraries require it, or when almost no users are left on the old version.
- Move to a new major version of a library only when the old one stops working or gets a security fix it needs.

## What needs whom

Tests run on GitHub Actions. Signed release builds still use `scripts/release.sh` on a computer that has the signing files, until a release workflow is added. Store submissions, new terms and paid account renewals need the account owner.
