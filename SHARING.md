# Card sharing protocol v1 (iOS + Android must match exactly)

Backend: Cloud Firestore (default) in asia-south1, project card-wallet-c992e. Accessed with Firebase ID token via REST
`https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents`. Rules: firebase/firestore.rules (tested on the emulator by firebase/rules_test.py).

## Keys (per user, P-256)
- Generate P-256 key pair once. `pub` = base64(X9.63 uncompressed point, 65 bytes). `priv` = raw 32-byte scalar.
- Protect: k = HKDF-SHA256(ikm = normalized recovery code, salt = 16 random, info = "securecardwallet-share-key-v1", 32); box = AES-GCM(k, priv) as nonce12||ct||tag.
- `/keys/{uid}` = { pub, salt(b64), box(b64), updatedAt } — only owner can read/write. New device: download & decrypt with recovery code; if absent, generate. A new pair replaces the old one on every device, so only make one when `/vaults/{uid}` is absent or its `check` opens with this device's code. "Start fresh" deletes the pair and the directory entry.
- `/directory/{sha256hex(lowercase(trim(email)))}` = { uid, pub, updatedAt } — get-only (no listing); only writable by the account whose token email hashes to the doc id and is confirmed (`email_verified`).

## Share
- Needs a confirmed email. Google and Apple sign-in emails arrive confirmed; email/password accounts get a link from Settings → Sharing or the share screen (`accounts:sendOobCode`, `VERIFY_EMAIL`), then renew their token.
- The rules only accept a share whose `fromEmail` is the sender's own confirmed email, and only the fields listed below.
- Plain payload JSON (platform neutral): {"v":1,"kind":"bankCard|discountCard|password|note","title","number","holder","expiry","cvv","pin","login","secret","website","notes","account","colorIndex"} ("account" is the account number of a bank card; older versions leave it out)
- Sender: ephemeral P-256 key e; z = ECDH(e.priv, recipient.pub); salt = 16 random; k = HKDF-SHA256(z, salt, info = "securecardwallet-share-v1" || e.pub(65) || recipient.pub(65), 32); box = AES-GCM(k, payload).
- `/shares/{auto}` = { from: uid, fromEmail, to: recipientUid, toEmail (shown in sender's Sent list), mode: "once"|"keep", kind, epk: b64(e.pub), salt, box, createdAt ms, expiresAt ms }
  - once: view-only, hidden numbers revealed on tap, no copy/save; deleted by recipient on close if it opened, and never shown again on that device; expires 24 h.
  - keep: recipient may "Save to vault" (creates own copy), then the share doc is deleted; expires 30 days if never opened.
- Sender sees "Sent" list (query from == uid) and can revoke (delete) anything not yet opened. Android and Windows also delete the expired shares they find there.
- Recipient inbox: query to == uid, ignore & delete where expiresAt < now.
  - Written but switched off in every app, until the server has the index and rules in the `firebase/*.expiry-draft` files: the inbox also asks for expiresAt > now + 5 min. The recipient can no longer see expired shares then, so only the sender can delete them.

## Implementation status (2026-12-02)
- iOS: Sharing.swift — ShareCrypto (CryptoKit P256), ShareCenter, Share button on item detail, Settings → Sharing (Shared with me / Sent with Revoke), ReceivedShareView (one-time view deletes on close; permanent → Save to my wallet).
- Android: Sharing.kt — ShareCrypto (JCA EC secp256r1 + ECDH), same UI as dialogs. Keys/directory published automatically on refresh (every 30 s while unlocked).
- Interop: Android unit test ShareTest.opensIosVector decrypts a share sealed by iOS CryptoKit.
