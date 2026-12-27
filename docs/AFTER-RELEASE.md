# After a release

Someone looks at every release about 30 minutes and about 24 hours after people can get it. The reasons to stop are written down before the release, so nobody has to decide under pressure what counts as bad.

## Before the release

1. Copy the form at the end of this page into the release's thread and fill it in. It holds no secrets, but keep known weaknesses out of public places.
2. Add reasons to stop that are special to this release. For example, if sync changed: "a synced card shows wrong or missing details".
3. Note the numbers from before the release: open Sentry issues, and today's Firestore use.
4. Set both checks to start by themselves, counted from when the store shows the new version, not from when it was submitted. A store can take hours or days to approve it.

## Reasons to stop

These apply to every release. One is enough.

| Reason | First step |
|---|---|
| Someone sees another person's data, or a key, password or card number leaks | Turn off sharing, sync or both with the remote switches, then withdraw |
| Cards, passwords or notes are lost or damaged | Turn off sync, then withdraw |
| The PIN or Face ID can be skipped, or people are locked out of their own data | Withdraw |
| The app crashes when it opens, or the same new crash reaches 2 or more people | Withdraw |
| Sign-in, sync, backup, sharing or account deletion fails for everyone on a platform | Turn off the part if it has a switch, otherwise withdraw |
| A serious security finding turns up in the released version | Turn off the part if it has a switch, then withdraw |
| Firestore use passes 80% of the free daily limit (40,000 reads or 16,000 writes) because of the release | Turn off sync |

A single crash, a bad review or a cosmetic fault isn't a reason to stop. Note it and fix it in the next version.

## The two checks

| Look at | How | 30 min | 24 h |
|---|---|---|---|
| The store shows the right version | Store page | Yes | Yes |
| New crashes in this version | Sentry: `cardwallet-apple`, `cardwallet-android`, only this version and the `production` environment | Yes | Yes |
| The website and remote switches answer | Open the website and its `/switches.json`: both load, and the switches are as they should be | Yes | Yes |
| Firestore use against the free daily limit | Firebase console, Firestore, Usage | Yes | Yes |
| Reviews and support messages | Store consoles and the support mailbox | Yes | Yes |
| Play's own crash and freeze numbers | Play Console, Android vitals. They run about two days late, so look again in the weekly report | No | If there are any |

No crashes after 30 minutes can simply mean that few people have updated, so say how many have if you know. Windows has no crash reports, so only messages from people show its faults.

End each check with one line: **all good**, **watch** (what, and when to look again) or **stop** (which reason). List what couldn't be checked and why. An unchecked line isn't a good one.

## How to stop or withdraw

Tell the owner at once with the reason and the step you suggest. These steps change what people have, so they need the owner's yes. Withdrawing doesn't remove the app from phones that already have it, so a fixed version should follow quickly.

- **Remote switch** (sync or sharing, all apps that read it): set it to `false` in `site/public/switches.json` and deploy the website. Apps pick it up at the next launch. This is the fastest step.
- **Google Play:** Play Console, the track's Releases tab, Manage rollout, Halt rollout. This also works for a full release. New people then get the previous version. People who already updated keep the new one until a fixed version with a higher version code is out. It isn't possible for the first release on a track. ([Google's help](https://support.google.com/googleplay/android-developer/answer/16285429))
- **App Store:** there is no way back to the previous version. Submit a fixed version and [ask for a faster review](https://developer.apple.com/help/app-review/after-submitting-for-review/request-expedited-review/). If it can't wait, use Pricing and Availability, Remove App From Sale. That takes up to 24 hours, and people who already have the app can still download it again. ([Apple's help](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-for-your-app-on-the-app-store/))
- **Windows copy given to others:** delete the download and tell the people who have it.
- **Firestore rules:** if the release changed them, put the previous rules back. Save a copy of the live rules before changing them.

## The form

```
Release: <app, version, build, commit>
Security review: <Pass or Pass with notes, commit>
Owner's yes: <date>
Reasons to stop: the list in docs/AFTER-RELEASE.md, and for this release:
- <reason, first step>
Before the release: <open Sentry issues>, <Firestore reads and writes today>
Live since: <time>
30-minute check (<time>): <all good, watch or stop>. Couldn't check: <what and why>
24-hour check (<time>): <all good, watch or stop>. Couldn't check: <what and why>
```
