# Store privacy answers

What Secure Card Wallet tells the stores about data. Keep these, `iOS/SecureCardWallet/PrivacyInfo.xcprivacy` and `site/public/privacy.html` in step. Changing the answers in the consoles needs the account owner's OK.

## What leaves the device

| Data | Why | Linked to the user? | Shared with third parties? |
|---|---|---|---|
| Email address, user ID | Sign-in (Firebase Auth) | Yes | No (Google is a service provider) |
| Encrypted vault records | Sync and sharing (Firestore). End-to-end encrypted, so not readable by us | Yes | No |
| Crash reports: crash type, stack trace, app/OS version, device model, anonymous session counts | Fix crashes and freezes (Sentry) | No | No (Sentry is a service provider) |

Never sent anywhere: card numbers, CVV, PINs, passwords, notes, recovery codes, screenshots, location, contacts, advertising IDs. Crash reports are scrubbed on the device first (`CrashReporting.swift`, `CrashReporting.kt`, `CrashScrubber`).

## App Store Connect → App Privacy

Add, on top of the existing Email Address and User ID entries:

- **Diagnostics → Crash Data**: collected; used for App Functionality; **not** linked to the user's identity; **not** used for tracking.
- **Diagnostics → Performance Data** (app hangs, crash-free sessions): same answers as Crash Data.

Tracking stays **No**.

## Google Play → App content → Data safety

Add:

- **App info and performance → Crash logs**: collected, not shared; "processed ephemerally": **No**; required or optional: **Optional** (users can turn it off in Settings); purpose: **App functionality** (and Analytics is *not* ticked).
- **App info and performance → Diagnostics**: same answers.

Keep: data is encrypted in transit (**Yes**); users can request deletion (**Yes**, Settings → Delete account and the delete-account page).

## Microsoft Store (when the Windows app ships)

Privacy policy URL is the same page. The Windows app sends no crash reports. If that is added, it must use the same Sentry settings and `CrashScrubber`.
