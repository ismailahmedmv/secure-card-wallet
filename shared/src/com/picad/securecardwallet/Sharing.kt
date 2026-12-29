package com.picad.securecardwallet

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.background
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.*
import java.util.Base64
import javax.crypto.KeyAgreement
import javax.crypto.spec.SecretKeySpec

// MARK: protocol v1 (SHARING.md — identical on iOS)

@Serializable
data class SharePayload(val v: Int = 1, val kind: String = "note", val title: String = "", val number: String = "", val holder: String = "", val expiry: String = "",
                        val cvv: String = "", val pin: String = "", val login: String = "", val secret: String = "", val website: String = "", val notes: String = "", val colorIndex: Int = 0) {
    /** A new vault item (own id) built from the shared data. */
    fun toVaultItem(): VaultItem? = PortableItem(java.util.UUID.randomUUID().toString(), kind, title, number, holder, expiry, cvv, pin, login, secret, website, notes, colorIndex, false, System.currentTimeMillis()).toVaultItem()
    companion object {
        fun of(i: VaultItem) = PortableItem.of(i).let { SharePayload(1, it.kind, it.title, it.number, it.holder, it.expiry, it.cvv, it.pin, it.login, it.secret, it.website, it.notes, it.colorIndex) }
        fun encode(p: SharePayload) = PortableItem.json.encodeToString(serializer(), p)
        fun decode(s: String) = runCatching { PortableItem.json.decodeFromString(serializer(), s) }.getOrNull()
    }
}

/** P-256 key pair as raw bytes: priv = 32-byte scalar, pub = 65-byte X9.63 uncompressed point. */
class ShareKey(val priv: ByteArray, val pub: ByteArray)

object ShareCrypto {
    private val params: ECParameterSpec by lazy { AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java) }
    private fun b32(n: BigInteger): ByteArray { val b = n.toByteArray(); return when { b.size == 32 -> b; b.size > 32 -> b.copyOfRange(b.size - 32, b.size); else -> ByteArray(32 - b.size) + b } }
    fun generate(): ShareKey {
        val kp = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        val w = (kp.public as ECPublicKey).w
        return ShareKey(b32((kp.private as ECPrivateKey).s), byteArrayOf(4) + b32(w.affineX) + b32(w.affineY))
    }
    private fun pubKey(x963: ByteArray) = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(BigInteger(1, x963.copyOfRange(1, 33)), BigInteger(1, x963.copyOfRange(33, 65))), params))
    private fun privKey(raw: ByteArray) = KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(BigInteger(1, raw), params))
    private fun ecdh(priv: ByteArray, pub: ByteArray): ByteArray = KeyAgreement.getInstance("ECDH").run { init(privKey(priv)); doPhase(pubKey(pub), true); generateSecret() }
    private fun key(z: ByteArray, salt: ByteArray, epk: ByteArray, rpk: ByteArray) =
        SecretKeySpec(BackupCrypto.hkdf(z, salt, "securecardwallet-share-v1".toByteArray() + epk + rpk), "AES")

    data class Sealed(val epk: ByteArray, val salt: ByteArray, val box: String)
    fun seal(plain: ByteArray, recipient: ByteArray): Sealed {
        require(recipient.size == 65 && recipient[0] == 4.toByte())
        val e = generate(); val salt = SyncCrypto.randomSalt()
        return Sealed(e.pub, salt, SyncCrypto.seal(plain, key(ecdh(e.priv, recipient), salt, e.pub, recipient)))
    }
    fun open(epk: ByteArray, salt: ByteArray, box: String, me: ShareKey): ByteArray? =
        runCatching { SyncCrypto.open(box, key(ecdh(me.priv, epk), salt, epk, me.pub)) }.getOrNull()
    fun keyBoxKey(code: String, salt: ByteArray) = SecretKeySpec(BackupCrypto.hkdf(RecoveryCode.normalize(code).toByteArray(), salt, "securecardwallet-share-key-v1".toByteArray()), "AES")
    fun emailHash(email: String) = MessageDigest.getInstance("SHA-256").digest(email.trim().lowercase().toByteArray()).joinToString("") { "%02x".format(it) }
}

data class Share(val id: String, val from: String, val fromEmail: String, val to: String, val toEmail: String, val mode: String, val kind: String,
                 val epk: String, val salt: String, val box: String, val createdAt: Long, val expiresAt: Long) {
    val once get() = mode == "once"
    val itemKind get() = PortableItem.kindOf(kind) ?: ItemKind.NOTE
    companion object {
        /** Whether the inbox asks the server only for shares that haven't expired (see firebase/firestore.rules.expiry-draft).
         *  Keep this off until the index in firebase/firestore.indexes.json.expiry-draft has been created: without it that query fails and the inbox stays empty. */
        const val ASKS_ONLY_FOR_UNEXPIRED = false
        /** The server compares with its own time when the request arrives, so ask for 5 minutes more than this device's time. */
        fun unexpired(now: Long) = "expiresAt" to now + 300_000L

        fun of(id: String, f: JSONObject): Share { fun s(k: String) = Firestore.str(f, k) ?: ""
        return Share(id, s("from"), s("fromEmail"), s("to"), s("toEmail"), s("mode"), s("kind"), s("epk"), s("salt"), s("box"), Firestore.int(f, "createdAt"), Firestore.int(f, "expiresAt")) } }
}

private fun Firestore.Companion.create(token: String, collection: String, fields: JSONObject) {
    val r = Http.call("POST", "$BASE/$collection", JSONObject().put("fields", fields).toString().toByteArray(), mapOf("Authorization" to "Bearer $token", "Content-Type" to "application/json"))
    if (r.code !in 200..299) throw SyncException("Sharing failed (${r.code}).")
}
/** Asks for the documents in [collection] where [field] is [value] and, with [above], another field is higher than a number. */
internal fun Firestore.Companion.queryBody(collection: String, field: String, value: String, above: Pair<String, Long>? = null): JSONObject {
    fun filter(name: String, op: String, v: JSONObject) = JSONObject().put("fieldFilter", JSONObject().put("field", JSONObject().put("fieldPath", name)).put("op", op).put("value", v))
    var condition = filter(field, "EQUAL", str(value))
    if (above != null) condition = JSONObject().put("compositeFilter", JSONObject().put("op", "AND")
        .put("filters", JSONArray().put(condition).put(filter(above.first, "GREATER_THAN", int(above.second)))))
    return JSONObject().put("structuredQuery", JSONObject().put("from", JSONArray().put(JSONObject().put("collectionId", collection))).put("where", condition))
}
private fun Firestore.Companion.query(token: String, collection: String, field: String, value: String, above: Pair<String, Long>? = null): List<Pair<String, JSONObject>> {
    val r = Http.call("POST", "$BASE:runQuery", queryBody(collection, field, value, above).toString().toByteArray(), mapOf("Authorization" to "Bearer $token", "Content-Type" to "application/json"))
    if (r.code !in 200..299) throw SyncException("Sharing failed (${r.code}).")
    val arr = JSONArray(r.body)
    return (0 until arr.length()).mapNotNull { arr.getJSONObject(it).optJSONObject("document") }.map { it.getString("name").substringAfterLast('/') to (it.optJSONObject("fields") ?: JSONObject()) }
}

class ShareCenter(private val offForTests: Boolean = false, private val onlyUnexpired: Boolean = Share.ASKS_ONLY_FOR_UNEXPIRED) {
    /** Off in tests, or for everyone when the remote "sharing" switch is off. */
    val disabled get() = offForTests || !RemoteSwitches.sharing
    var inbox by mutableStateOf(listOf<Share>()); private set
    var sent by mutableStateOf(listOf<Share>()); private set
    var busy by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)
    /** Sharing needs a confirmed email, so nobody can pose as someone else's address. */
    var needsConfirmation by mutableStateOf(false); private set
    private var cache: Pair<String, ShareKey>? = null   // (uid + recovery code, key pair)
    private var published: String? = null
    /** Received shares this device is done with. They stay out of the inbox even if deleting them has to wait for a connection. */
    private val finished = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    companion object {
        /** A new key pair replaces the old one on every device, so only the account's own recovery code may make one.
         *  A device still holding a different code (sync asks for the right one) must leave the existing pair alone. */
        fun mayCreateKey(code: String, vault: SyncManager.Meta?) = vault == null || SyncManager.verify(code, vault)
    }

    /** Held while a key pair or share is being written, and during account deletion, so nothing is published again after it was deleted. */
    private val writing = Mutex()
    suspend fun <T> paused(work: suspend () -> T): T = writing.withLock { work() }

    /** Load or create this account's key pair (private key sealed with the recovery code) and publish the public key. Call with [writing] held. */
    private fun myKey(account: AccountStore, token: String): ShareKey {
        val s = account.session ?: throw SyncException("Sign in first."); val code = account.recoveryCode ?: throw SyncException("Set up your recovery code first.")
        val fs = Firestore(token)
        val key = cache?.takeIf { it.first == s.uid + code }?.second ?: run {
            val f = fs.get("keys/${s.uid}")
            val existing = f?.let { runCatching {
                val salt = Base64.getDecoder().decode(Firestore.str(it, "salt")); val pub = Base64.getDecoder().decode(Firestore.str(it, "pub"))
                ShareKey(SyncCrypto.open(Firestore.str(it, "box")!!, ShareCrypto.keyBoxKey(code, salt))!!, pub) }.getOrNull() }
            if (existing == null && !mayCreateKey(code, SyncManager.meta(s.uid, fs))) throw SyncException("Enter the recovery code from your other device first, in Settings → Sync.")
            existing ?: ShareCrypto.generate().also { k -> val salt = SyncCrypto.randomSalt(); val b = Base64.getEncoder()
                fs.set("keys/${s.uid}", JSONObject().put("pub", Firestore.str(b.encodeToString(k.pub))).put("salt", Firestore.str(b.encodeToString(salt)))
                    .put("box", Firestore.str(SyncCrypto.seal(k.priv, ShareCrypto.keyBoxKey(code, salt)))).put("updatedAt", Firestore.int(System.currentTimeMillis()))) }
        }
        cache = s.uid + code to key
        val pub = Base64.getEncoder().encodeToString(key.pub)
        val confirmed = IdToken.emailConfirmed(token)
        needsConfirmation = s.email.isNotBlank() && !confirmed
        if (s.email.isNotBlank() && confirmed && published != s.uid + s.email + pub) {
            runCatching { fs.set("directory/${ShareCrypto.emailHash(s.email)}", JSONObject().put("uid", Firestore.str(s.uid))
                .put("pub", Firestore.str(pub)).put("updatedAt", Firestore.int(System.currentTimeMillis()))) }
                .onSuccess { published = s.uid + s.email + pub }
        }
        return key
    }

    suspend fun send(item: VaultItem, email: String, once: Boolean, account: AccountStore): Boolean {
        if (disabled) { message = "Sharing is paused for maintenance. Please try again later."; return false }
        busy = true; message = null
        return try {
            if (account.session?.email?.isBlank() == true) account.refreshProviders()
            val me = account.session ?: throw SyncException("Sign in first.")
            if (me.email.isBlank()) throw SyncException("Sharing needs an email address. Add one in Settings → Sign-in methods.")
            val t = account.freshToken() ?: throw SyncException("Sign in again.")
            val target = email.trim().lowercase()
            withContext(Dispatchers.IO) { writing.withLock {
                myKey(account, t)
                if (needsConfirmation) throw SyncException("Confirm your email address first.")
                val d = Firestore(t).get("directory/${ShareCrypto.emailHash(target)}") ?: throw SyncException("No Secure Card Wallet user with that email. Ask them to update the app, open Settings and confirm their email if asked.")
                val uid = Firestore.str(d, "uid") ?: throw SyncException("No Secure Card Wallet user with that email.")
                if (uid == me.uid) throw SyncException("That's your own account.")
                val sealed = ShareCrypto.seal(SharePayload.encode(SharePayload.of(item)).toByteArray(), Base64.getDecoder().decode(Firestore.str(d, "pub")))
                if (sealed.box.length >= 40_000) throw SyncException("This item is too long to share.")   // the server's limit
                val now = System.currentTimeMillis(); val b = Base64.getEncoder()
                Firestore.create(t, "shares", JSONObject().put("from", Firestore.str(me.uid)).put("fromEmail", Firestore.str(me.email)).put("to", Firestore.str(uid))
                    .put("toEmail", Firestore.str(target)).put("mode", Firestore.str(if (once) "once" else "keep")).put("kind", Firestore.str(PortableItem.of(item).kind))
                    .put("epk", Firestore.str(b.encodeToString(sealed.epk))).put("salt", Firestore.str(b.encodeToString(sealed.salt))).put("box", Firestore.str(sealed.box))
                    .put("createdAt", Firestore.int(now)).put("expiresAt", Firestore.int(now + (if (once) 24L else 24L * 30) * 3_600_000L)))
            } }
            message = if (once) "Sent a one-time view to $target." else "Shared a copy with $target."
            refresh(account); true
        } catch (e: Exception) { message = e.message ?: "Sharing failed."; false } finally { busy = false }
    }

    /** After the person opened the link: get a new token and publish this account so others can find it. */
    suspend fun recheckConfirmation(account: AccountStore) {
        busy = true; message = null
        try {
            if (account.freshToken(renew = true) == null) { message = "Couldn't check. Try again."; return }
            refresh(account)
            message = if (needsConfirmation) "Not confirmed yet. Open the link in the email first." else "Email confirmed. You can share now."
        } finally { busy = false }
    }

    private fun received(uid: String, t: String) = Firestore.query(t, "shares", "to", uid, if (onlyUnexpired) Share.unexpired(System.currentTimeMillis()) else null)
    private fun sentBy(uid: String, t: String) = Firestore.query(t, "shares", "from", uid)

    suspend fun refresh(account: AccountStore) {
        if (disabled || !account.recoveryReady) return
        val uid = account.session?.uid ?: return; val t = account.freshToken() ?: return
        val now = System.currentTimeMillis()
        withContext(Dispatchers.IO) {
            runCatching { writing.withLock { myKey(account, t) } }
            runCatching { received(uid, t).map { (id, f) -> Share.of(id, f) } }.getOrNull()?.let { rows ->
                rows.filter { it.expiresAt < now || it.id in finished }.forEach { runCatching { Firestore(t).delete("shares/${it.id}") } }
                withContext(Dispatchers.Main) { inbox = rows.filter { it.expiresAt >= now && it.id !in finished }.sortedByDescending { it.createdAt } } }
            runCatching { sentBy(uid, t).map { (id, f) -> Share.of(id, f) } }.getOrNull()?.let { rows ->
                // The recipient's app deletes them too, but may never be opened, and with [onlyUnexpired] it no longer sees them.
                rows.filter { it.expiresAt < now }.forEach { runCatching { Firestore(t).delete("shares/${it.id}") } }
                withContext(Dispatchers.Main) { sent = rows.filter { it.expiresAt >= now }.sortedByDescending { it.createdAt } } }
        }
    }

    /** Throws a [SyncException] that says why when the share can't be opened. */
    suspend fun open(s: Share, account: AccountStore): SharePayload {
        val t = account.freshToken() ?: throw SyncException("Couldn't reach the server. Try again.")
        return withContext(Dispatchers.IO) {
            val d = Base64.getDecoder(); val k = writing.withLock { myKey(account, t) }
            runCatching { ShareCrypto.open(d.decode(s.epk), d.decode(s.salt), s.box, k)?.let { SharePayload.decode(it.decodeToString()) } }.getOrNull()
                ?: throw SyncException("This share couldn't be opened. Ask the sender to share it again.")
        }
    }

    /** Removes this account's directory entry, every share it sent or received, and its key pair. Throws when something couldn't be deleted. */
    suspend fun deleteAll(uid: String, email: String, t: String) {
        if (offForTests) return   // deleting must work even while sharing is switched off
        cache = null; published = null   // first, so a deletion that stops halfway is published again
        withContext(Dispatchers.IO) {
            val fs = Firestore(t)
            // The directory entry first, so nobody can send this account anything new. The server refuses to delete one that isn't there.
            val entry = "directory/${ShareCrypto.emailHash(email)}"
            if (email.isNotBlank() && fs.get(entry)?.let { Firestore.str(it, "uid") } == uid) fs.delete(entry)
            fun shares() = (sentBy(uid, t) + received(uid, t)).map { it.first }
            shares().forEach { runCatching { fs.delete("shares/$it") } }   // the other person may have just deleted it
            if (shares().isNotEmpty()) throw SyncException("Some shares couldn't be deleted.")
            fs.delete("keys/$uid")
        }
        inbox = emptyList(); sent = emptyList()
    }

    suspend fun remove(s: Share, account: AccountStore) {
        // A received share leaves the inbox at once, so it can't be opened again meanwhile. The rest finishes even if the caller's screen closes.
        if (s.to == account.session?.uid) { finished += s.id; inbox = inbox.filterNot { it.id == s.id } }
        withContext(NonCancellable) {
            val t = account.freshToken() ?: return@withContext
            val deleted = withContext(Dispatchers.IO) { runCatching { Firestore(t).delete("shares/${s.id}") }.isSuccess }
            if (deleted) sent = sent.filterNot { it.id == s.id }
        }
    }

    /** "Start fresh": the old key pair can't be opened without the lost code, so remove it and stop others from sending to it. */
    suspend fun removeKeys(account: AccountStore) {
        if (offForTests) return   // deleting must work even while sharing is switched off
        val s = account.session ?: return; val t = account.freshToken() ?: return
        withContext(Dispatchers.IO) {
            if (s.email.isNotBlank()) runCatching { Firestore(t).delete("directory/${ShareCrypto.emailHash(s.email)}") }
            runCatching { Firestore(t).delete("keys/${s.uid}") }
        }
        cache = null; published = null
    }
}

// MARK: UI

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ConfirmEmailNote(shares: ShareCenter, account: AccountStore, scope: kotlinx.coroutines.CoroutineScope) {   // the caller's scope: this note goes away while the check is still running
    Column {
        Text("Confirm that ${account.session?.email} is yours to share items and receive them.", fontSize = 13.sp)
        FlowRow {
            TextButton(enabled = !shares.busy, modifier = Modifier.testTag("sendConfirmation"), onClick = { scope.launch { shares.message = account.sendConfirmation() } }) { Text("Send link") }
            TextButton(enabled = !shares.busy, modifier = Modifier.testTag("recheckConfirmation"), onClick = { scope.launch { shares.recheckConfirmation(account) } }) { Text("I've confirmed") }
        }
    }
}

@Composable
fun ShareItemDialog(item: VaultItem, shares: ShareCenter, account: AccountStore, onDone: () -> Unit) {
    var email by remember { mutableStateOf("") }; var once by remember { mutableStateOf(true) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { shares.message = null; shares.refresh(account) }
    AlertDialog(onDismissRequest = onDone, icon = { Icon(Icons.Rounded.IosShare, null) }, title = { Text("Share ${item.kind.title}") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(email, { email = it }, label = { Text("Their email") }, singleLine = true, modifier = Modifier.fillMaxWidth().testTag("shareEmail"),
                keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Email))
            Choice(listOf("One-time view", "Permanent copy"), if (once) 0 else 1) { once = it == 0 }
            Text(if (once) "They can open it once and can't save it to their wallet. It disappears when they close it, or after 24 hours."
                 else "They can save their own copy to their wallet. Unopened shares expire after 30 days.", fontSize = 12.sp, color = LocalContentColor.current.copy(0.65f))
            Text("They need Secure Card Wallet and an account with this email.", fontSize = 12.sp, color = LocalContentColor.current.copy(0.65f))
            if (shares.needsConfirmation) ConfirmEmailNote(shares, account, scope)
            shares.message?.let { Text(it, color = Color(0xFFFF9500), fontSize = 13.sp) }
        }
    }, confirmButton = { TextButton(enabled = Validation.email(email) && !shares.busy && !shares.needsConfirmation, onClick = { scope.launch { if (shares.send(item, email, once, account)) onDone() } }) {
        Text(if (shares.busy) "Sending…" else "Send") } }, dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } })
}

@Composable
fun SharingSettings(shares: ShareCenter, account: AccountStore, store: VaultStore,
                    row: @Composable (ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                    section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    var inbox by remember { mutableStateOf(false) }; var sent by remember { mutableStateOf(false) }
    var opened by remember { mutableStateOf<Share?>(null) }
    val scope = rememberCoroutineScope(); val ink = LocalContentColor.current
    LaunchedEffect(account.session?.uid) { shares.refresh(account) }
    section("Sharing") {
        if (shares.needsConfirmation) {
            ConfirmEmailNote(shares, account, scope)
            shares.message?.let { Text(it, color = Color(0xFFFF9500), fontSize = 13.sp) }
        }
        row(Icons.Rounded.MoveToInbox, "Shared with me", ink, { if (shares.inbox.isNotEmpty()) Text("${shares.inbox.size}", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp,
            modifier = Modifier.clip(CircleShape).background(Color(0xFFFF3B30)).padding(horizontal = 8.dp, vertical = 2.dp)) }) { inbox = true }
        row(Icons.Rounded.Send, "Sent", ink, { if (shares.sent.isNotEmpty()) Text("${shares.sent.size}", color = ink.copy(0.6f)) }) { sent = true }
        Text("Share a card from its detail screen. Shares are end-to-end encrypted for the recipient only.", fontSize = 12.sp, color = ink.copy(0.6f), modifier = Modifier.padding(vertical = 8.dp))
    }
    if (inbox) AlertDialog(onDismissRequest = { inbox = false }, title = { Text("Shared with me") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (shares.inbox.isEmpty()) Text("Nothing shared with you yet.")
            shares.inbox.forEach { s -> ShareRow(s, "${s.itemKind.title} from ${s.fromEmail.ifBlank { "someone" }}") { opened = s; inbox = false } }
        }
    }, confirmButton = { TextButton(onClick = { inbox = false }) { Text("Close") } })
    if (sent) AlertDialog(onDismissRequest = { sent = false }, title = { Text("Sent") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (shares.sent.isEmpty()) Text("No pending shares.")
            shares.sent.forEach { s ->
                val row = @Composable { ShareRow(s, "${s.itemKind.title} to ${s.toEmail}", null) }
                val revoke = @Composable { TextButton(onClick = { scope.launch { shares.remove(s, account) } }) { Text("Revoke", color = Color(0xFFFF6B6B)) } }
                if (largeText) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End) { row(); revoke() }
                else Row(verticalAlignment = Alignment.CenterVertically) { Box(Modifier.weight(1f)) { row() }; revoke() }
            }
        }
    }, confirmButton = { TextButton(onClick = { sent = false }) { Text("Close") } })
    opened?.let { s -> ReceivedShareDialog(s, shares, account, store) { opened = null } }
}

@Composable private fun ShareRow(s: Share, title: String, onClick: (() -> Unit)?) {
    val icon = when (s.itemKind) { ItemKind.BANK_CARD -> Icons.Rounded.CreditCard; ItemKind.DISCOUNT_CARD -> Icons.Rounded.Loyalty; ItemKind.PASSWORD -> Icons.Rounded.Key; ItemKind.NOTE -> Icons.Rounded.StickyNote2 }
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconTile(icon, Color(0xFF0A84FF), 34); Spacer(Modifier.width(12.dp))
        Column { Text(title); Text(if (s.once) "One-time view" else "Permanent copy", fontSize = 12.sp, color = LocalContentColor.current.copy(0.6f)) }
    }
}

@Composable
fun ReceivedShareDialog(s: Share, shares: ShareCenter, account: AccountStore, store: VaultStore, onClose: () -> Unit) {
    var payload by remember { mutableStateOf<SharePayload?>(null) }; var error by remember { mutableStateOf<String?>(null) }; var reveal by remember(LocalTimesLeft.current) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(s.id) {
        try { payload = shares.open(s, account); if (s.once && payload?.toVaultItem() != null) scope.launch(start = CoroutineStart.UNDISPATCHED) { shares.remove(s, account) } } catch (e: CancellationException) { throw e }
        catch (e: Exception) { error = (e as? SyncException)?.message ?: "Couldn't reach the server. Try again." }
    }
    val item = remember(payload) { payload?.toVaultItem() }
    // Start right away: this dialog, and its scope, are gone as soon as onClose() takes effect.
    fun remove() { scope.launch(start = CoroutineStart.UNDISPATCHED) { shares.remove(s, account) } }
    AlertDialog(onDismissRequest = onClose, title = { Text(if (s.once) "One-time view" else "Shared with you") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            when {
                item != null -> {
                    if (item.kind == ItemKind.BANK_CARD || item.kind == ItemKind.DISCOUNT_CARD) CardFace(item, reveal = reveal)
                    Text(item.title, fontWeight = FontWeight.Bold, fontSize = 18.sp, lineHeight = 1.3.em)
                    if (item.kind != ItemKind.DISCOUNT_CARD) TextButton(onClick = { reveal = !reveal }) { Icon(if (reveal) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, null); Spacer(Modifier.width(6.dp)); Text(if (reveal) "Hide" else "Reveal") }
                    listOf(Triple("Card number", if (item.kind == ItemKind.BANK_CARD) CardLogic.formatted(item.number) else item.number, item.kind == ItemKind.BANK_CARD),
                        Triple("Cardholder", item.holder, false), Triple("Expiry", item.expiry, false), Triple("CVV/CVC", item.cvv, true), Triple("PIN", item.pin, true),
                        Triple("Login", item.login, false), Triple("Password", item.secret, true), Triple("Website", item.website, false),
                        Triple(if (item.kind == ItemKind.NOTE) "Note" else "Notes", item.notes, item.kind == ItemKind.NOTE)).filter { it.second.isNotEmpty() }.forEach { (l, v, secret) ->
                        Column { Text(l, fontSize = 12.sp, color = LocalContentColor.current.copy(0.6f)); Text(if (secret && !reveal) "•".repeat(v.length.coerceIn(4, 16)) else v, fontFamily = FontFamily.Monospace) }
                    }
                    if (s.once) Text("One-time view — this disappears when you close it.", fontSize = 12.sp, color = LocalContentColor.current.copy(0.6f))
                }
                error != null -> Text(error!!)
                else -> CircularProgressIndicator()
            }
            Text("From ${s.fromEmail}", fontSize = 12.sp, color = LocalContentColor.current.copy(0.6f))
        }
    }, confirmButton = {
        if (item != null && !s.once) TextButton(modifier = Modifier.testTag("saveShare"), onClick = { store.upsert(item); remove(); onClose() }) { Text("Save to my wallet") }
        else TextButton(onClick = onClose) { Text("Close") }
    }, dismissButton = { if (item != null && !s.once) TextButton(onClick = onClose) { Text("Later") } })
}
