# Release checks

Every release that people outside the team can get, however small, goes through these steps. That means the stores, public or outside testers, and a Windows copy given to others. TestFlight and Play internal testing for the team don't need them.

## How to release

1. **To our own testers:** Actions, Release, Run workflow, and type the version. Or run `scripts/release.sh start 1.2.0`. It needs nobody after that. It tests every app, uploads to TestFlight and Google Play's internal testing, and makes the signed Windows copy (in the run's artifacts, for 90 days). It sets the version and build number itself, so no file has to change first. Builds are counted for each version: 1.2.0 (1), 1.2.0 (2), then 1.3.0 (1). For a version that should go to the stores, also tick "Also run the full test afterwards" (`FULL_TEST=true scripts/release.sh start 1.2.0`). That starts a run of its own, "Full test of a release", on exactly the commit testers got. The Apple part takes many hours on GitHub's Macs, so leave it off for quick test builds. If a part of it fails for no fault of the app, choose "Re-run failed jobs" there.
2. **Before the stores:** when the security review has answered, Actions, Stores, "Check that it is ready". It passes only if testers have the build and the security scans, the full test and the review passed for exactly that commit.
3. **To everyone:** Actions, Stores, "Release to everyone", with what's new in a sentence or two. The run then waits. The owner opens it on GitHub, sees which builds would go out, and chooses Review deployments, Approve. That one yes releases on Google Play and sends the App Store build to Apple's review, which releases it when it is approved. Without the yes, nothing happens. "Practice the release" does the same and changes nothing.
4. **Once people can get it:** Actions, Stores, "Mark it as released". That tag is where the next security review starts.

Claude can start every step, but never gives the yes: only the owner approves a run that waits for the `store-release` environment. The Microsoft Store has no step yet.

If a part fails, choose "Re-run failed jobs" in the same run. It keeps its build number and doesn't upload twice. After a fix is merged, start a new run with the same version: only what testers don't have from that commit is built. "Dry run" does everything except the uploads and the tags. The Release workflow can't publish to a store.

| Tag | Means |
|---|---|
| `build-1.2.0-1` | This commit is 1.2.0 (1), on every platform. No other commit can get that number |
| `test-apple-1.2.0-1` | 1.2.0 (1) went to our testers. For Windows, the signed copy was made |
| `test-android-1.2.0-38000` | The same for Android, with Google Play's own number |
| `full-test-android-<commit>` | The full test passed for this commit |
| `ready-android-1.2.0-38000` | This build may be released, once the owner says yes |
| `android-1.2.0` | Released |

## The steps

1. Every check on the pull requests has passed, including the [automatic scans](#automatic-scans-on-every-change).
2. The [full test](#the-full-test) has passed on every platform that is being released. For a major release, the [checks below](#checks-for-a-major-release) have passed too.
3. The [independent security review](docs/SECURITY-REVIEW.md) of exactly this commit answered Pass or Pass with notes.
4. The [reasons to stop](docs/AFTER-RELEASE.md) are written down for this release.
5. The owner has said yes to this release.
6. After the release, the [checks at 30 minutes and 24 hours](docs/AFTER-RELEASE.md) are done.

Pull requests merge without asking once every check passes, and TestFlight uploads for the team need no approval. A live store release always needs the owner's yes.

## Automatic scans on every change

The Security scans workflow (`.github/workflows/security.yml`) runs by itself on every pull request and every change to `main`:

| Scan | Finds | Known and accepted (the baseline) |
|---|---|---|
| Leaked keys | Keys and passwords in the files and in the branch's whole history (gitleaks) | `.gitleaks.toml` |
| Library holes | Published holes in the libraries inside the Android, Windows, iPhone, iPad and Mac apps, including the ones other libraries bring in (osv.dev) | `scripts/library-scan-baseline.txt` |

Only findings outside the baseline fail. The library scan doesn't cover build tools and test libraries, which aren't in the apps, or holes that nobody has published. A hole published today can fail a pull request that didn't cause it.

### When a scan fails

This repository and its logs are public. Don't describe in a pull request, commit, log or baseline how a hole that is still in the live apps could be used. Tell the owner privately.

- **Leaked key:** run `scripts/check.sh secrets` on a computer to see where it is. Treat the key as stolen: cancel it and make a new one first, then remove it from the code. Deleting the line isn't enough, because the history keeps it. Add it to `.gitleaks.toml` only if it is public by design or already cancelled.
- **Library hole:** update the library to the fixed version. If there's no fix, or the app doesn't use the part with the hole, add a line with a neutral reason to `scripts/library-scan-baseline.txt`. The next security review reads every new line there.
- **The scan itself broke** (a download failed, or osv.dev didn't answer): run it again. Don't merge around it.

## The full test

Uses the whole app like a person would, on every platform it is on, before every release. It uses made-up cards, and a stand-in or a local emulator in place of the live service. Start it on GitHub: Actions, Tests, Run workflow, `full`. One part at a time: `full-screens` (Windows, and the screens it shares with Android), `full-android` or `full-apple`. After a fix, `full-one-test` runs only the screen tests you name. On a computer: `scripts/full-test.sh` lists the parts.

| Part | What it does |
|---|---|
| Every screen, button and setting | Adds, edits, shares and deletes cards, passwords and notes, changes every setting, locks and unlocks with right and wrong PINs, works without a network, signs out and in, erases, deletes the account |
| Pictures in every style | Every screen in both themes, light and dark, with normal and very large text. Fails when words are cut off, broken, hidden or on top of each other, or when a screen reader can't name a button |
| Two devices | Sync both ways, changes made offline, a wrong recovery code, backup and restore, and that nobody can read or change someone else's cards, with the server's real rules on Google's emulator |
| Random taps | The same thousands of random taps every time. Nothing may crash |
| Update | Fills the version people have now with cards and settings, installs the new one over it, and looks whether everything is still there |
| Speed | A wallet of 2,000 items: opening, saving, scrolling and searching |
| Android 8 and 16 | All of the above that needs a phone, on emulators, plus turning the phone, Google's accessibility checks and very large text |
| Code checks | SwiftLint and Android Lint |

`scripts/test-results.py <run>` says in a few lines what passed and what failed, and why. Nobody has to read the logs. When only GitHub's machine was at fault, `scripts/test-results.py again <run>` runs those parts once more.

Then, for the same commit:

- **Look at the new pictures.** Only those that changed since somebody last looked: `scripts/test-results.py pictures <run> <folder>` saves them. When they are fine, `scripts/test-results.py seen <run>` remembers them in `scripts/pictures-seen.json`, which goes into the repository. Apple's own check sometimes calls whole text cut off. The known cases are listed under `isFine` in `FullTest.swift`: add one only after looking at its picture. Three reviewers who didn't write the change each report on their own subject: a critic for the whole app, one for animations, one for speed.
- **Read the crash and hang reports** from testers (checks 7 and 8 below).
- **Try it on a real phone.** Camera, NFC, fingerprint and face, and signing in with Google and Apple only work there. Ask the owner before installing anything on their own phone.
- **Fix what was found, and run the failed parts again.** Report big problems right away.
- **End with one list for the owner:** works, fixed, still broken, not tested and why.

After a release, put the released commits in `OLD_ANDROID`, `OLD_IOS` and `OLD_WINDOWS` at the top of `scripts/full-test.sh`, so that the next update test starts from what people have.

## Checks for a major release

Run these before a major release goes to TestFlight / a Play testing track, and again before production. Everything here is free. The tests run on GitHub's standard machines, started by hand and only while the repository is public. The other checks are scripts that run on a computer with the right tools and sign-ins. Phased (staged) release is deliberately not used.

| # | Check | How | Who |
|---|---|---|---|
| 1 | Tests | On GitHub: Actions, Tests, Run workflow. `scripts/test.sh` runs the same tests on a computer. | Claude |
| 2 | Secret scan | GitHub runs it on every change (above). On a computer: `scripts/check.sh secrets`. Once per Mac: `scripts/check.sh hook` blocks commits with secrets. | Claude |
| 3 | Lint | `scripts/check.sh lint` (SwiftLint bug/privacy rules incl. "no console logging"; Android Lint incl. accessibility). GitHub runs it as part of the full test. | Claude |
| 4 | Accessibility | `scripts/check.sh a11y` runs Apple's accessibility audit on the main screens. Android: Google's Accessibility Scanner app on the QA build, plus the accessibility part of the pre-launch report (#6). | Claude; Scanner needs a phone |
| 5 | Dependencies | The library scan (above) is green on `main`: open Actions, Security scans, Run workflow for a fresh answer. Dependabot alerts and security-fix PRs on GitHub (`.github/dependabot.yml`). Check there are none open. | Claude |
| 6 | Play pre-launch report | Automatic for every upload to a Play testing track: Google runs the app on real phones and reports crashes, accessibility, security and performance. Read it in Play Console → Test and release → Pre-launch report before promoting. Its test account must be a QA account with fake cards only. | Claude in Play Console |
| 7 | Crashes and freezes | Sentry (stack traces, via the Sentry connector), plus `scripts/store-health.py` for Xcode Organizer diagnostics and Android vitals. Fix anything new before promoting. | Claude |
| 8 | Tester and user feedback | `scripts/store-health.py` reads TestFlight feedback, App Store reviews and Play reviews. `scripts/schedule-health.sh` runs it every Monday 09:00 and saves a report in the shared folder's `health/`. | Claude |
| 9 | Remote switches | `site/public/switches.json` turns sync or sharing off for everyone without a release. To use: set the switch to `false`, then `firebase deploy --only hosting` from `site/`. Apps pick it up on next launch (cache: 5 minutes). Check it's back to `true` after a fix ships. | Claude; deploy needs the Firebase login on the Mac |
| 10 | Privacy answers | If data handling changed, update `docs/STORE-PRIVACY.md`, the privacy manifest, `privacy.html`, and (with the owner's OK) the store forms. | Claude + owner OK |

## Crash reporting (Sentry)

- Sentry org "delevance" (US region): projects `cardwallet-apple` (iPhone, iPad, Mac) and `cardwallet-android`. In each project's Security & Privacy settings, keep "Prevent storing of IP addresses" and the default data scrubber on.
- Off unless a DSN is set: `SENTRY_DSN` in `iOS/project.yml`, `SENTRY_DSN` buildConfigField in `Android/app/build.gradle.kts`. A DSN can only send reports, so it's fine in the repo.
- Off in Debug builds, UI tests, and when the user turns off Settings → Send crash reports (on by default).
- Reports carry no breadcrumbs, screenshots, view hierarchy, user, IP or network data, and error messages are scrubbed of numbers, emails, URLs and keys. SwiftLint blocks adding extra data to reports.
- iOS symbols: upload the dSYMs after each archive so stack traces have file and line:
  `sentry-cli debug-files upload --org delevance --project cardwallet-apple <archive>.xcarchive/dSYMs` (token in `~/.sentryclirc`, never in the repo).
- Android: app classes aren't renamed by R8 and line numbers are kept, so traces read fine without a mapping upload.
