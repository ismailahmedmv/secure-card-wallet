# Release checks (every major release)

Run these before a major release goes to TestFlight / a Play testing track, and again before production. Everything here is free. The tests run on GitHub's standard machines, started by hand and only while the repository is public. The other checks are scripts that run on a computer with the right tools and sign-ins. Phased (staged) release is deliberately not used.

| # | Check | How | Who |
|---|---|---|---|
| 1 | Tests | On GitHub: Actions, Tests, Run workflow. `scripts/test.sh` runs the same tests on a computer. | Claude |
| 2 | Secret scan | `scripts/check.sh secrets` (gitleaks, whole history). Once per Mac: `scripts/check.sh hook` blocks commits with secrets. | Claude |
| 3 | Lint | `scripts/check.sh lint` (SwiftLint bug/privacy rules incl. "no console logging"; Android Lint incl. accessibility). Old findings are in baselines; only new ones fail. | Claude |
| 4 | Accessibility | `scripts/check.sh a11y` runs Apple's accessibility audit on the main screens. Android: Google's Accessibility Scanner app on the QA build, plus the accessibility part of the pre-launch report (#6). | Claude; Scanner needs a phone |
| 5 | Dependencies | Dependabot alerts and security-fix PRs on GitHub (`.github/dependabot.yml`). Check there are none open. | Claude |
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
