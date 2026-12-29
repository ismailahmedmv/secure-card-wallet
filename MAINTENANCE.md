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
| Each spring (Apple's deadline was 28 April in 2026) | Move `runs-on` in `ci.yml` and `testflight.yml` to GitHub's newest Xcode machine, then run the Release workflow for `apple` | Apple only accepts uploads built with the latest SDK. |
| Before 31 August | Raise `compileSdk`/`targetSdk` by one in `Android/app/build.gradle.kts`, update Android tooling, run `scripts/release.sh android` | Play hides apps that target an old Android version from new users. (API 36 was due in 2026; expect 37 in 2027.) |
| Any time a store emails | Answer policy, Data safety or App Privacy questions | Unanswered notices can get the app pulled. |
| Once a year | Sign in to Play Console, App Store Connect and Firebase console | Google can close Play accounts that look abandoned. Check that nothing is waiting. |

Doing the Android and iOS updates together, once a year (for example in March), meets both deadlines.

## The yearly update, step by step

1. **Update tools.** In `ci.yml` and `testflight.yml`, change `xcode-27` to the newest Xcode machine that GitHub offers, and `macos-26-intel` too once simulators work there (see the note in `ci.yml`; GitHub plans to end its Intel Macs in 2027). Raise the XcodeGen version and its checksum in `ci.yml` too. In `Android/`, update the Gradle wrapper (`./gradlew wrapper --gradle-version <latest>`) and the plugin versions in `Android/build.gradle.kts` to the newest stable releases that support the new target SDK.
2. **Update libraries, on purpose.** Bump each version in `Android/app/build.gradle.kts` and `Windows/build.gradle.kts` to its newest stable release (both compile `shared/`, so keep Kotlin and Compose in step), and Google Sign-In's `exactVersion` in `iOS/project.yml`. Skip any that need code changes unless the old one stops working.
3. **Raise the targets.** Android: `compileSdk` and `targetSdk`. Read Google's "behavior changes" page for that Android version first.
4. **Pick the new version**, for example 1.2.0. The Release workflow puts it in every app and numbers the builds itself. The version in the project files is only what test builds show.
5. **Test.** On GitHub, open Actions, choose Tests, then Run workflow. `scripts/test.sh` runs the same tests on a computer.
   For Windows, run the Windows package workflow, which tests first.
6. **Build and upload.** Run the Release workflow with that version. It includes step 5, and the two upload workflows below.
7. **Release** with the Stores workflow. Follow the steps in [RELEASE-CHECKS.md](RELEASE-CHECKS.md), which include a security review before and two checks after.

## iPhone and iPad builds for TestFlight

The TestFlight workflow (`.github/workflows/testflight.yml`) tests the app, then signs it with Apple's cloud certificate and uploads it. If a test fails, nothing is uploaded. The build goes to TestFlight only. It is not sent for review or released.

The Release workflow runs it: Actions, Release, platform `apple`, or `scripts/release.sh start 1.2.0 apple`. It needs no approval, so start it only when a build should go to TestFlight.

The builds of each version are counted: 1.2.0 (1), 1.2.0 (2), then 1.3.0 (1). Apple allows starting again at 1 for iPhone and iPad apps, and the Mac runs the iPad app. A separate Mac app, such as a Mac Catalyst one, would need a number that keeps going up across versions. Version 1.1.0 can't be used again: its last build is 40611.

Set-up, once, in the repository's Settings, Environments, New environment, named `testflight`:

- Required reviewers: none. To approve each upload by hand again, add the owner here and leave "Prevent self-review" off.
- Deployment branches and tags: Selected branches and tags, `main` only. This keeps the key away from every other branch, so don't loosen it, and check changes to the workflows and `scripts/release.sh` before they are merged.
- Environment secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (the whole text of the `.p8` file).

Don't add them as repository secrets: workflows on any branch could then read them.

The key is an App Store Connect **team** key with the **Admin** role, which cloud signing needs. A team key works for every app in the account and can't be limited to one, so use a key made only for GitHub, and revoke it in App Store Connect if it could have been seen. The key doesn't expire, and Apple renews the cloud certificate.

## Android builds for Google Play testing

The Google Play testing workflow (`.github/workflows/play-testing.yml`) tests the app, builds the release bundle, then signs it with the upload key and puts it on the **internal testing** track. If a test fails, nothing is uploaded. It can't release to everyone: the script only names the internal track, and its Google account may only release to testing tracks.

To run it: Actions, Google Play testing, Run workflow (branch `main`). For a new version use the Release workflow, which runs this one. People see the same number as on the iPhone, such as 1.2.0 (1), in the app's settings. Google Play also has a number of its own, the minutes since 1 December 2026, because it only takes a higher one than every earlier one, across all versions. So don't upload one by hand with a higher number than that. If a store review is under way, the upload stops instead of cancelling it.

No Google key is stored. GitHub vouches for each run and Google gives it a 10-minute pass, but only for this repository, branch `main` and the environment `play-testing`.

Set-up on Google's side, once, by an owner of the Google Cloud project that holds the service account. Open Cloud Shell (shell.cloud.google.com), fill in the first two lines and paste the block. It's free. If Google asks for a billing account or a card, stop.

```bash
(
PROJECT=your-project-id
ACCOUNT=the-service-account-email
REPO=1485505560
set -eu
gcloud services enable androidpublisher.googleapis.com iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com --project="$PROJECT"
gcloud iam workload-identity-pools create secure-card-wallet --project="$PROJECT" --location=global --display-name="Secure Card Wallet"
gcloud iam workload-identity-pools providers create-oidc github --project="$PROJECT" \
  --location=global --workload-identity-pool=secure-card-wallet \
  --issuer-uri=https://token.actions.githubusercontent.com \
  --attribute-mapping='google.subject=assertion.sub,attribute.repository_id=assertion.repository_id' \
  --attribute-condition="assertion.repository_id=='$REPO' && assertion.ref=='refs/heads/main' && assertion.environment=='play-testing'"
NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
POOL="projects/$NUMBER/locations/global/workloadIdentityPools/secure-card-wallet"
gcloud iam service-accounts add-iam-policy-binding "$ACCOUNT" --project="$PROJECT" --condition=None \
  --role=roles/iam.workloadIdentityUser --member="principalSet://iam.googleapis.com/$POOL/attribute.repository_id/$REPO" > /dev/null
echo "PLAY_SERVICE_ACCOUNT:   $ACCOUNT"
echo "PLAY_IDENTITY_PROVIDER: $POOL/providers/github"
)
```

1485505560 is this repository's number on GitHub. Unlike its name, nobody else can ever get it. The block is safe in a project that other apps use: it only adds. This app gets a trust pool of its own, so it can't change or widen another app's, and the block stops at the first error, for example if a pool with this name is already there.

Set-up on GitHub's side, once, in the repository's Settings, Environments, New environment, named `play-testing`:

- Deployment branches and tags: Selected branches and tags, `main` only. Do this before adding any secret, and don't loosen it.
- Environment secrets, from the block above: `PLAY_IDENTITY_PROVIDER` and `PLAY_SERVICE_ACCOUNT`. They give no access by themselves. As secrets, they stay out of the public logs.
- Environment secrets for signing: `ANDROID_KEYSTORE_BASE64` (on the Mac, `base64 -i <keystore file> | pbcopy` copies it), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`.

Don't add them as repository secrets: workflows on any branch could then read them. Check changes to the workflows and the scripts they run before they are merged.

Before storing the upload key, check in Play Console (the Play app signing page) that the app signing key certificate and the upload key certificate have different fingerprints. If they are the same, don't put the key on GitHub: it would be the app's real signing key. If they differ, a leaked upload key can't change the app by itself, because uploading also needs access to the Play account, and the account owner can have Google replace it (same page, "Request upload key reset"). Keep a backup of the key either way.

## The store step

"Release to everyone" in the Stores workflow (`.github/workflows/stores.yml`) uses rights that exist only in the GitHub environment `store-release`. GitHub opens it only to `main`, and only after the owner approves the run. The test uploads keep their smaller rights.

Set-up, once, by the owner:

1. **GitHub**, Settings, Environments, New environment, `store-release`, before anything else:
   - Required reviewers: the owner. "Prevent self-review": off, because runs are started from the owner's account.
   - "Allow administrators to bypass": off.
   - Deployment branches and tags: Selected branches and tags, `main` only.
2. **Google Cloud**, in Cloud Shell, in the same project as the test uploads. It's free. If Google asks for a card, stop. It makes a second account that only an approved run can use, and changes nothing else:

   ```bash
   (
   PROJECT=your-project-id
   set -eu
   POOL="projects/$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')/locations/global/workloadIdentityPools/secure-card-wallet"
   ACCOUNT="scw-store-release@$PROJECT.iam.gserviceaccount.com"
   gcloud iam service-accounts create scw-store-release --project="$PROJECT" --display-name="Secure Card Wallet store release"
   gcloud iam workload-identity-pools providers create-oidc github-store --project="$PROJECT" \
     --location=global --workload-identity-pool=secure-card-wallet \
     --issuer-uri=https://token.actions.githubusercontent.com \
     --attribute-mapping='google.subject=assertion.sub,attribute.environment=assertion.environment' \
     --attribute-condition="assertion.repository_id=='1485505560' && assertion.ref=='refs/heads/main' && assertion.environment=='store-release'"
   gcloud iam service-accounts add-iam-policy-binding "$ACCOUNT" --project="$PROJECT" --condition=None \
     --role=roles/iam.workloadIdentityUser --member="principalSet://iam.googleapis.com/$POOL/attribute.environment/store-release" > /dev/null
   echo "PLAY_SERVICE_ACCOUNT:   $ACCOUNT"
   echo "PLAY_IDENTITY_PROVIDER: $POOL/providers/github-store"
   )
   ```
3. **Play Console**, Users and permissions, Invite new users: that account's address, for this app only, with "View app information" and "Release to production".
4. **GitHub**, the secrets of `store-release`: the two values from step 2, and `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` as in `testflight`. Not as repository secrets.
5. Run Stores, "Practice the release", and approve it. It tries every right and changes nothing.

What this protects against: a leaked test key or a changed branch can't release. What it doesn't: somebody who can act as the owner on GitHub can also approve.

## Keeping iOS package versions exact

Google Sign-In is pinned, but the small packages it pulls in still follow version ranges. The first time `scripts/test.sh ios` runs on a Mac without an `iOS/Package.resolved`, it saves one. Commit that file to lock those versions too. After that, the script copies it into the generated project before each build. When you bump Google Sign-In, delete the file, run the tests and commit the new one.

## Every few years

- Raise the minimum OS (`minSdk` in Android, `deploymentTarget` in `iOS/project.yml`) when the stores or libraries require it, or when almost no users are left on the old version.
- Move to a new major version of a library only when the old one stops working or gets a security fix it needs.

## What needs whom

Tests and TestFlight builds run on GitHub Actions, and TestFlight and Google Play testing builds upload by themselves when the tests pass. A store release needs one yes from the account owner. New store terms, legal forms and paid account renewals need the owner too.
