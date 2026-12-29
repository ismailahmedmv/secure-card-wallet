# Secure Card Wallet for Windows

The Windows version of Secure Card Wallet: a Compose Desktop (Kotlin/JVM) app for Windows 10 version 2004 and later, 64-bit. It is made for the Microsoft Store.

The vault logic, sync, sharing, backup and most screens are in `../shared`. The Android app compiles the same files, so a change there affects both apps: run both sets of tests. This folder holds only what is specific to Windows.

## Test and build

You need JDK 21. The app folder and package can only be made on Windows; the tests also run on macOS and Linux.

On Windows, from this folder (there is no `gradlew.bat`, so Java starts the wrapper):

```powershell
java -classpath gradle/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain test createDistributable
```

On macOS or Linux: `./gradlew test`

The finished app folder is `build/compose/binaries/main/app/SecureCardWallet`.

## Make the Store package

Needs the Windows SDK.

```powershell
.\packaging\make-msix.ps1 -IdentityName "<Name>" -Publisher "<CN=...>" -PublisherDisplayName "PICAD PVT LTD"
```

- Copy the three values exactly from Partner Center > Product management > Product identity. Without them the script uses placeholders, which the Store rejects.
- The version comes from `appVersion` in `build.gradle.kts`, with `.0` added. Raise it for every Store upload.
- The package is written to `build/msix`. It is unsigned on purpose: the Store signs it, so there is no certificate to keep or renew.
- To try it on your own PC, add `-TestSign`. The script then makes a copy signed with a self-signed certificate instead, and prints the install commands. Don't upload that `-test.msix` file to the Store.

The **Windows package** workflow in GitHub Actions does the same when "Self-signed copy" is unticked. It only runs when started by hand, only while the repository is public, and keeps the package for 90 days. Give it the identity values when you start it, or save them as the repository variables `MSIX_IDENTITY_NAME`, `MSIX_PUBLISHER` and `MSIX_PUBLISHER_DISPLAY_NAME`. GitHub shows the start button once the workflow file is on the default branch.

`store-listing.md` has the draft text for the Store page.

## Signed app without the Store

The Store is on hold for now. Until then the app can be signed for free, for our own PCs only:

1. Start the **Windows package** workflow with "Self-signed copy" ticked, or the **Tests** workflow with "windows". It also installs the copy on GitHub's machine, opens it and removes it again (`packaging/check-signed-copy.ps1`).
2. Download `SecureCardWallet-msix` and follow the `INSTALL.txt` inside. GitHub keeps the download for 90 days, so keep the zip somewhere safe.

The certificate's private key never leaves the machine that made the package, and is deleted with it. So each run makes a new certificate, which every PC has to trust before Windows installs that copy. The certificate lasts 20 years. Each copy also gets a higher version number, so it can be installed over an older one without removing it, which would delete the vault. Don't offer this copy as a public download: nobody should have to trust a certificate by hand.

To sign for the public without the Store or a paid certificate, the [SignPath Foundation](https://signpath.org/terms) signs open source projects for free. The repository must be public, and Windows then names "SignPath Foundation" as the publisher.

The Store version counts as a different app. It starts empty, and sync brings the items back after signing in with the recovery code.

## Google sign-in and Drive backup

Set these in `gradle.properties`, from a Google Cloud OAuth client of type "Desktop app":

- `scw.google.clientId`
- `scw.google.clientSecret` (Google doesn't treat it as a secret for desktop apps)

While the ID is empty, the app hides Google sign-in and Drive backup.

## Not in the first version

- Windows Hello (the vault opens with the PIN)
- Adding a card by camera, photo or NFC
- Choosing the app icon
- Crash reports

## Check on a real Windows PC before release

Use the installed test package, not only the app folder: Windows treats the two differently.

- [ ] It installs and opens from the Start menu, with a sharp icon in Start, the taskbar and Alt+Tab
- [ ] In a wide window the menu is at the side and cards are in rows. In a narrow one the tabs are at the bottom
- [ ] "Open website" on a password opens the browser
- [ ] Email: create an account, sign in, reset the password
- [ ] Google sign-in, including cancelling it
- [ ] Sync with a phone, in both directions, including edits and deletions
- [ ] Sharing with a phone, in both directions: one-time view, saved copy, revoke
- [ ] Drive backup, then restore on a clean install with the recovery code
- [ ] A copied secret isn't in clipboard history (Win+V), and is cleared after 60 seconds
- [ ] Screenshots and screen recording don't show the vault (Snipping Tool, Print Screen, a screen share)
- [ ] After several wrong PINs, the wait is still there when the app or the PC restarts
- [ ] It locks when minimised and when left idle
- [ ] Opening it a second time doesn't start a second copy
- [ ] Deleting the account removes the account, synced vault, Drive backup and local data
- [ ] Uninstalling removes local data: reinstall, and the old vault is gone. Look for leftovers in `%APPDATA%`, `%LOCALAPPDATA%` and the user folder
- [ ] Text and icons are sharp at 100%, 150% and 200% scaling, and when moved between screens
- [ ] Everything can be used with only the keyboard, and the focused control is easy to see
- [ ] Light, dark and automatic themes
