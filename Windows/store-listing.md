# Microsoft Store listing (draft)

Check every line against the finished Windows app before submitting. If the release has no Google client ID, remove every mention of Google.

## Name

Secure Card Wallet

## Short description

Keep your bank cards, loyalty cards, passwords and notes in one encrypted vault. Open it with a PIN, sync it with your phone, and share an item securely with someone you trust.

## Description

Secure Card Wallet keeps the details you look up again and again in one encrypted place: bank cards, loyalty and discount cards, passwords and private notes.

Your vault is encrypted on your PC. The key that opens it is protected by your Windows sign-in, and the app has its own PIN. When you sync or back up, your data is encrypted before it leaves your PC, and only your recovery code can open it. We can't read your vault.

Use the same account on your phone and your PC, and your items stay in sync. If you get a new computer, sign in and enter your recovery code to get them back.

You can also share one item with another Secure Card Wallet user by email. Let them view it once, or give them a copy to keep. The item is encrypted so that only they can open it.

The app is free. It has no ads and no tracking.

Good to know:
- You need an account (email or Google) and an internet connection to set up the app.
- Keep your recovery code safe. We can't recover it for you.
- This app stores card details. It doesn't make payments and isn't connected to your bank.
- Windows Hello and adding cards by camera or NFC aren't available in the Windows version.

## Features

- Bank cards, loyalty cards, passwords and notes in one vault, with one search for all of them
- Loyalty cards show a barcode the shop can scan
- AES-256 encryption on your PC, with the key protected by your Windows sign-in
- PIN lock with four or six digits, and longer waits after repeated wrong PINs
- Sync between your devices, encrypted before it leaves them
- Share an item for one-time viewing, or as a copy to keep
- Optional encrypted backup to your own Google Drive
- Password generator with a strength indicator
- Warnings for expired cards and cards about to expire
- Copied card numbers and passwords are cleared from the clipboard after 60 seconds
- Light and dark themes

## Search terms

At most 7 terms, 40 characters each, 21 words in total.

1. card wallet
2. password manager
3. encrypted vault
4. loyalty cards
5. secure notes
6. card organizer
7. password generator

## Properties

| Field | Value |
|---|---|
| Category | Security. Alternative: Productivity |
| Price | Free, no in-app purchases |
| Publisher | PICAD PVT LTD |
| Support contact | To be confirmed by the owner |
| Privacy policy URL | To be confirmed by the owner: `https://<Firebase Hosting address>/privacy.html` (the page is `site/public/privacy.html`; publish the version that mentions Windows first) |
| Accesses, collects or transmits personal information | Yes: email address, user ID and encrypted vault contents |
| System requirements | Windows 10 version 2004 or later, 64-bit, internet connection |

Partner Center must be a **company** account. Store policy 10.8.3 doesn't allow apps that need card details from individual accounts.

Screenshots: at least one is required and four or more are recommended. Use made-up cards and passwords only. The app blocks screenshots, so take them from a development build that has the block turned off.

## Notes for certification

> Secure Card Wallet is a vault for the user's own card details, passwords and notes.
>
> Demo account: [OWNER TO ADD: email, password and recovery code of an account made for testing, with sample items]. Choose "Continue with Email", then "Already have an account? Sign in". Enter the recovery code when asked, then choose any PIN.
>
> To test sharing, a second account is needed: [OWNER TO ADD].
>
> No payments are processed. The app doesn't connect to banks or card networks and sells nothing. Card details are stored only for the user's own reference and are encrypted on the PC before any sync or backup.
>
> To delete an account: Settings > Account > Delete account.

The demo account's email must already be confirmed, or sharing won't work. Enter its details only in Partner Center, never in this repository.

## Why the app needs runFullTrust

For the restricted capability question:

> This is a packaged desktop application built with Kotlin and Compose Desktop, and it runs on its own bundled Java runtime. That kind of app must run as a full-trust desktop process. It also calls standard Windows desktop functions to protect its key with the user's Windows account, block screen capture of its window, and keep copied secrets out of clipboard history. It doesn't ask for administrator rights, install services or drivers, or change system settings.

## Age rating answers (suggested)

The owner must answer the real questionnaire. Its wording can differ.

| Topic | Answer |
|---|---|
| Type of app | Utility, productivity or other. Not a game or social network |
| Violence, fear, sexual content, bad language, drugs, gambling | No |
| Users can interact or exchange content | Yes. A user can send an item privately to another user by email address. No public posts, chat or profiles |
| Shares the user's personal information with other people | Yes, only when the user sends an item: the recipient sees the sender's email address and the item |
| Shares the user's location | No |
| Digital purchases | No |
| Web browser or unrestricted internet access | No |
| Aimed at children under 13 | No |
