package com.picad.securecardwallet

import androidx.compose.ui.unit.em
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

// MARK: platform-neutral item (identical JSON on iOS)

@Serializable
data class PortableItem(
    val id: String, val kind: String = "note", val title: String = "", val number: String = "", val holder: String = "", val expiry: String = "",
    val cvv: String = "", val pin: String = "", val login: String = "", val secret: String = "", val website: String = "", val notes: String = "",
    val colorIndex: Int = 0, val favorite: Boolean = false, val updated: Long = 0,
    /** Null when a version of the app that doesn't know this field wrote the item. */
    val account: String? = null,
) {
    fun toVaultItem(): VaultItem? {
        val k = kindOf(kind) ?: return null
        return VaultItem(id.lowercase(), k, title, number, holder, expiry, cvv, pin, login, secret, website, notes, colorIndex, favorite, updated, account.orEmpty())
    }
    companion object {
        private val names = mapOf(ItemKind.BANK_CARD to "bankCard", ItemKind.DISCOUNT_CARD to "discountCard", ItemKind.PASSWORD to "password", ItemKind.NOTE to "note")
        fun kindOf(s: String) = names.entries.firstOrNull { it.value == s }?.key
        fun of(i: VaultItem) = PortableItem(i.id.lowercase(), names.getValue(i.kind), i.title, i.number, i.holder, i.expiry, i.cvv, i.pin,
            i.login, i.secret, i.website, i.notes, i.colorIndex, i.favorite, i.updated, i.account)
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }
        fun encode(p: PortableItem) = json.encodeToString(serializer(), p)
        fun decode(s: String) = runCatching { json.decodeFromString(serializer(), s) }.getOrNull()
    }
}

object SyncCrypto {
    const val CHECK = "securecardwallet-sync-check"
    fun key(code: String, salt: ByteArray) = SecretKeySpec(BackupCrypto.hkdf(RecoveryCode.normalize(code).toByteArray(), salt, "securecardwallet-sync-v1".toByteArray()), "AES")
    fun seal(plain: ByteArray, key: SecretKeySpec): String {
        val nonce = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(128, nonce))
        return Base64.getEncoder().encodeToString(nonce + c.doFinal(plain))
    }
    fun open(b64: String, key: SecretKeySpec): ByteArray? = runCatching {
        val d = Base64.getDecoder().decode(b64)
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, d, 0, 12))
        c.doFinal(d, 12, d.size - 12)
    }.getOrNull()
    fun randomSalt() = ByteArray(16).also { SecureRandom().nextBytes(it) }
}

class SyncException(msg: String) : Exception(msg)

class Firestore(private val token: String) {
    companion object { const val BASE = "https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents"
        fun str(v: String) = JSONObject().put("stringValue", v); fun int(v: Long) = JSONObject().put("integerValue", v.toString()); fun bool(v: Boolean) = JSONObject().put("booleanValue", v)
        fun str(f: JSONObject, k: String): String? = f.optJSONObject(k)?.optString("stringValue")
        fun int(f: JSONObject, k: String): Long = f.optJSONObject(k)?.let { it.optString("integerValue").toLongOrNull() } ?: 0L
        fun bool(f: JSONObject, k: String): Boolean = f.optJSONObject(k)?.optBoolean("booleanValue") ?: false
    }
    private fun call(method: String, url: String, body: JSONObject? = null): JSONObject? {
        val h = mutableMapOf("Authorization" to "Bearer $token"); if (body != null) h["Content-Type"] = "application/json"
        val r = Http.call(method, url, body?.toString()?.toByteArray(), h)
        if (r.code == 404) return null
        if (r.code !in 200..299) throw SyncException(if (r.code == 403) "Sync isn't allowed for this account." else "Sync failed (${r.code}).")
        return runCatching { JSONObject(r.body) }.getOrDefault(JSONObject())
    }
    fun get(path: String) = call("GET", "$BASE/$path")?.optJSONObject("fields")
    fun set(path: String, fields: JSONObject) { call("PATCH", "$BASE/$path", JSONObject().put("fields", fields)) }
    fun delete(path: String) { call("DELETE", "$BASE/$path") }
    fun list(path: String): List<Pair<String, JSONObject>> {
        val out = mutableListOf<Pair<String, JSONObject>>(); var page: String? = null
        do {
            val r = call("GET", "$BASE/$path?pageSize=300" + (page?.let { "&pageToken=" + URLEncoder.encode(it, "UTF-8") } ?: "")) ?: break
            val docs = r.optJSONArray("documents") ?: JSONArray()
            for (i in 0 until docs.length()) { val d = docs.getJSONObject(i); out += d.getString("name").substringAfterLast('/') to (d.optJSONObject("fields") ?: JSONObject()) }
            page = r.optString("nextPageToken").ifEmpty { null }
        } while (page != null)
        return out
    }
}

// MARK: merge planning (same rules as iOS SyncPlanner)

data class RemoteRecord(val updated: Long, val deleted: Boolean, val box: String)
data class SyncPlan(val applyLocal: List<PortableItem>, val removeLocal: List<String>, val push: List<PortableItem>, val pushDeletes: Map<String, Long>)

object SyncPlanner {
    /** Items that were changed, added or deleted here while a sync was running. What the server had doesn't replace them. The next sync compares them again. */
    fun changedMeanwhile(before: List<VaultItem>, now: List<VaultItem>): Set<String> {
        val old = before.associateBy { it.id }; val new = now.associateBy { it.id }
        return (old.keys + new.keys).filter { old[it] != new[it] }.toSet()
    }
    fun plan(local: List<PortableItem>, tombstones: Map<String, Long>, remote: Map<String, RemoteRecord>, decrypt: (RemoteRecord) -> PortableItem?, restored: Set<String> = emptySet()): SyncPlan {
        val apply = mutableListOf<PortableItem>(); val remove = mutableListOf<String>(); val push = mutableListOf<PortableItem>(); val del = mutableMapOf<String, Long>()
        val byId = local.groupBy { it.id }.mapValues { (_, v) -> v.maxBy { it.updated } }
        for ((id, r) in remote) {
            val l = byId[id]; val t = tombstones[id]
            if (t != null) {
                val item = if (r.updated > t && !r.deleted) decrypt(r) else null
                if (item != null) apply += item else if (!r.deleted || r.updated < t) del[id] = t
                continue
            }
            if (r.deleted) { if (l != null) {
                // Newer than the deletion, so a device that hasn't sent its own deletion yet doesn't win either.
                if (id in restored) push += l.copy(updated = maxOf(l.updated, r.updated + 1)) else if (l.updated <= r.updated) remove += id else push += l }; continue }
            if (l != null) {
                if (r.updated > l.updated) decrypt(r)?.let { item ->
                    // Edited in an older version, which dropped the account number: keep ours and send it back.
                    if (item.account == null && !l.account.isNullOrEmpty()) item.copy(account = l.account, updated = r.updated + 1).let { apply += it; push += it }
                    else apply += item
                } else if (l.updated > r.updated) push += l
            } else decrypt(r)?.let { apply += it }
        }
        local.filter { it.id !in remote }.distinctBy { it.id }.forEach { push += byId.getValue(it.id) }
        tombstones.filterKeys { it !in remote }.forEach { (id, t) -> del[id] = t }
        return SyncPlan(apply.sortedBy { it.id }, remove.sorted(), push.sortedBy { it.id }, del)
    }
}

// MARK: manager

class SyncManager(private val prefs: Prefs, private val offForTests: Boolean = false) {
    /** Off in tests, or for everyone when the remote "sync" switch is off. */
    val disabled get() = offForTests || !RemoteSwitches.sync
    data class Meta(val salt: ByteArray, val check: String)
    var busy by mutableStateOf(false); private set
    var status by mutableStateOf<String?>(null)
    var needsCode by mutableStateOf(false)
    var lastSync by mutableLongStateOf(prefs.getLong("sync.last", 0L)); private set
    /** The account whose synced wallet this device joined without having finished a sync yet. */
    private var joining by mutableStateOf(prefs.getString("sync.joining", null))
    private fun saveJoining(uid: String?) { joining = uid; prefs.edit().run { if (uid == null) remove("sync.joining") else putString("sync.joining", uid) }.apply() }

    /** True while this device is still missing the items of the synced wallet it joined. */
    fun awaitsFirstSync(account: AccountStore) = joining != null && joining == account.session?.uid
    /** Why those items aren't here yet, when sync is switched off for everyone. */
    fun pausedNote(account: AccountStore) = if (!RemoteSwitches.sync && awaitsFirstSync(account)) "$PAUSED Your items will appear when it's back." else null
    /** Uses the synced wallet's own code on this device. The first sync then brings its items. */
    fun join(code: String, account: AccountStore) {
        saveJoining(account.session?.uid)   // first, so a crash in between can't lose it
        account.storeRecoveryCode(RecoveryCode.normalize(code).chunked(4).joinToString("-"), true)
        needsCode = false
    }

    companion object {
        /** The server refuses an item whose sealed text is this long (firestore.rules). About 44,000 letters. */
        private const val MAX_BOX = 60_000
        const val PAUSED = "Sync is paused for maintenance."
        fun meta(uid: String, fs: Firestore): Meta? {
            val f = fs.get("vaults/$uid") ?: return null
            // Damaged isn't the same as missing: "missing" makes a new vault key.
            val salt = Firestore.str(f, "salt")?.let { runCatching { Base64.getDecoder().decode(it) }.getOrNull() }
            return Meta(salt ?: throw SyncException("Your synced vault couldn't be read."), Firestore.str(f, "check") ?: throw SyncException("Your synced vault couldn't be read."))
        }
        fun verify(code: String, meta: Meta) = SyncCrypto.open(meta.check, SyncCrypto.key(code, meta.salt))?.decodeToString() == SyncCrypto.CHECK
    }

    /** Null only when the server says this account has no synced vault. Throws when that can't be checked. */
    suspend fun remoteMeta(account: AccountStore): Meta? {
        if (offForTests) return null   // also checked while sync is switched off: "no vault" would make a new recovery code
        val uid = account.session?.uid ?: return null; val t = account.freshToken() ?: throw SyncException("Couldn't reach your account.")
        return withContext(Dispatchers.IO) { meta(uid, Firestore(t)) }.also { if (it == null && joining == uid) saveJoining(null) }
    }

    /** Switches this device to the synced vault's code. Returns what to tell the person, or null when it worked. */
    suspend fun useCode(code: String, store: VaultStore, account: AccountStore): String? {
        val m = try { remoteMeta(account) } catch (e: CancellationException) { throw e } catch (e: Exception) { return "Couldn't reach the server. Try again." }
        if (m == null) return "This account has no synced vault any more. Close this and choose Sync now."
        if (!verify(code, m)) return "That code doesn't match your account."
        join(code, account); syncNow(store, account)
        return null
    }

    /** True when everything on this device is now also on the server. */
    /** The items as the last sync left them. They are on the server already, so they don't need another sync. */
    var settled: List<VaultItem>? = null; private set

    suspend fun syncNow(store: VaultStore, account: AccountStore): Boolean {
        if (offForTests || busy || !account.recoveryReady) return false
        val uid = account.session?.uid ?: return false; val code = account.recoveryCode ?: return false
        busy = true
        try {
            if (disabled) withContext(Dispatchers.IO) { RemoteSwitches.refresh() }   // it may be back on
            if (disabled) { status = null; return false }
            val token = account.freshToken() ?: throw SyncException("Sign in again to sync.")
            val before = store.items; val local = before.map(PortableItem::of); val tombs = store.tombstones.toMap(); val restored = store.restored
            val tooLong = mutableListOf<PortableItem>()
            val result = withContext(Dispatchers.IO) {
                val fs = Firestore(token)
                var meta = meta(uid, fs)
                if (meta == null) {
                    val salt = SyncCrypto.randomSalt(); val check = SyncCrypto.seal(SyncCrypto.CHECK.toByteArray(), SyncCrypto.key(code, salt))
                    fs.set("vaults/$uid", JSONObject().put("salt", Firestore.str(Base64.getEncoder().encodeToString(salt))).put("check", Firestore.str(check))
                        .put("v", Firestore.int(1)).put("updatedAt", Firestore.int(System.currentTimeMillis())))
                    meta = Meta(salt, check)
                }
                if (!verify(code, meta)) return@withContext null
                val key = SyncCrypto.key(code, meta.salt)
                val remote = fs.list("vaults/$uid/items").associate { (id, f) -> id to RemoteRecord(Firestore.int(f, "updated"), Firestore.bool(f, "deleted"), Firestore.str(f, "box") ?: "") }
                val plan = SyncPlanner.plan(local, tombs, remote, { r -> SyncCrypto.open(r.box, key)?.let { PortableItem.decode(it.decodeToString()) } }, restored)
                plan.push.forEach { p ->
                    val box = SyncCrypto.seal(PortableItem.encode(p).toByteArray(), key)
                    if (box.length >= MAX_BOX) tooLong += p   // the others still sync
                    else fs.set("vaults/$uid/items/${p.id}", JSONObject().put("box", Firestore.str(box)).put("updated", Firestore.int(p.updated)).put("deleted", Firestore.bool(false)))
                }
                plan.pushDeletes.forEach { (id, t) -> fs.set("vaults/$uid/items/$id", JSONObject().put("box", Firestore.str("")).put("updated", Firestore.int(t)).put("deleted", Firestore.bool(true))) }
                plan
            }
            if (result == null) { needsCode = true; status = "Sync paused: enter the recovery code you use on your other devices."; return false }
            needsCode = false; val untouched = store.items === before
            store.clearTombstones(result.pushDeletes.keys); store.clearRestored(restored, result.push - tooLong.toSet())
            val changed = SyncPlanner.changedMeanwhile(before, store.items)
            val apply = result.applyLocal.mapNotNull { it.toVaultItem() }.filter { it.id !in changed }; val remove = result.removeLocal.toSet() - changed
            if (apply.isNotEmpty() || remove.isNotEmpty()) store.applySync(apply, remove)
            if (untouched) settled = store.items
            if (joining == uid) saveJoining(null)
            lastSync = System.currentTimeMillis(); prefs.edit().putLong("sync.last", lastSync).apply()
            val n = apply.size + remove.size
            status = if (tooLong.isNotEmpty()) "\"${tooLong[0].title}\" is too long to sync, so it is only on this device. Make it shorter to sync it."
                else if (n > 0) "Synced — $n change${if (n == 1) "" else "s"} from your other devices." else null
            return tooLong.isEmpty()
        } catch (e: CancellationException) { throw e }   // the app was locked meanwhile
        catch (e: Exception) { status = "Sync will retry: " + (e.message ?: "network error"); return false } finally { busy = false }
    }

    /** Returns false when something is left. A new recovery code can't open what is left. */
    suspend fun deleteRemote(account: AccountStore): Boolean {
        if (offForTests) return true   // deleting must work even while sync is switched off
        val uid = account.session?.uid ?: return false; val t = account.freshToken() ?: return false
        return runCatching { deleteRemote(uid, t) }.isSuccess
    }
    /** Same, for deleting the account: throws when something couldn't be deleted. */
    suspend fun deleteRemote(uid: String, t: String) {
        if (offForTests) return
        withContext(Dispatchers.IO) {
            val fs = Firestore(t)
            fs.list("vaults/$uid/items").forEach { (id, _) -> fs.delete("vaults/$uid/items/$id") }
            fs.delete("vaults/$uid")
        }
        if (joining == uid) saveJoining(null)
    }
    /** Keeps sync from running during [work], so it can't put back what is being deleted. */
    suspend fun <T> paused(work: suspend () -> T): T {
        while (busy) delay(100)
        busy = true
        return try { work() } finally { busy = false }
    }
}

// MARK: UI

@Composable
fun SyncSettings(sync: SyncManager, store: VaultStore, account: AccountStore,
                 row: @Composable (ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                 section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    val scope = rememberCoroutineScope(); var enter by remember { mutableStateOf(false) }
    val ink = LocalContentColor.current
    section("Sync") {
        row(Icons.Rounded.CloudSync, "Sync across devices", ink, {
            if (sync.busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            else Text(if (sync.lastSync > 0) LocalPlatform.current.relativeTime(sync.lastSync) else "Not yet", color = Dim, fontSize = 13.sp)
        }, null)
        row(Icons.Rounded.Sync, "Sync now", ink, {}) { scope.launch { sync.syncNow(store, account) } }
        if (sync.needsCode) row(Icons.Rounded.Key, "Enter recovery code", ink, {}) { enter = true }
        if (!RemoteSwitches.sync) Text(sync.pausedNote(account) ?: SyncManager.PAUSED, fontSize = 12.sp, color = LocalPalette.current.warning, modifier = Modifier.testTag("syncPaused"))
        sync.status?.let { Text(it, fontSize = 12.sp, color = if (sync.needsCode) LocalPalette.current.warning else Dim) }
        Text("Your cards sync end-to-end encrypted between all your devices signed in to this account. Only your recovery code can unlock them.",
            fontSize = 12.sp, color = Dim, modifier = Modifier.padding(vertical = 8.dp))
    }
    if (enter) SyncCodeDialog(sync, store, account) { enter = false }
}

@Composable
fun SyncCodeDialog(sync: SyncManager, store: VaultStore, account: AccountStore, onDone: () -> Unit) {
    var code by remember { mutableStateOf("") }; var error by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AlertDialog(onDismissRequest = onDone, title = { Text("Recovery code") }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Enter the recovery code from the device you set up first. This device will then use the same code.")
            OutlinedTextField(code, { code = it }, singleLine = true, placeholder = { Text("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX") }, textStyle = LocalTextStyle.current.copy(fontFamily = FontFamily.Monospace))
            error?.let { Text(it, color = LocalPalette.current.warning) }
        }
    }, confirmButton = { TextButton(enabled = RecoveryCode.isValid(code) && !busy, onClick = { busy = true; scope.launch {
        error = null; error = sync.useCode(code, store, account)
        busy = false; if (error == null) onDone() } }) { Text("Unlock") } }, dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } })
}

@Composable
fun RestoreFromSyncScreen(meta: SyncManager.Meta, sync: SyncManager, shares: ShareCenter, account: AccountStore, store: VaultStore, onFresh: () -> Unit) {
    var code by remember { mutableStateOf("") }; var error by remember { mutableStateOf<String?>(null) }; var confirmFresh by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AppBackground {
        Column(Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(Icons.Rounded.CloudSync, null, Modifier.size(44.dp), tint = Color(0xFF32ADE6))
            Text("Welcome back", fontSize = 28.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
            Text("Your wallet is synced from another device. Enter your recovery code to unlock it here.", color = Dim)
            OutlinedTextField(code, { code = it }, label = { Text("Recovery code") }, singleLine = true, modifier = Modifier.fillMaxWidth().testTag("restoreCodeField"),
                textStyle = LocalTextStyle.current.copy(fontFamily = FontFamily.Monospace))
            error?.let { Text(it, color = LocalPalette.current.warning) }
            PrimaryButton("Unlock", light = true, enabled = RecoveryCode.isValid(code)) {
                if (!SyncManager.verify(code, meta)) error = "That code doesn't match your account."
                else { sync.join(code, account); scope.launch { sync.syncNow(store, account) } }
            }
            TextButton(onClick = { confirmFresh = true }, modifier = Modifier.fillMaxWidth()) { Text("I lost my code — start fresh", color = LocalPalette.current.danger) }
        }
    }
    if (confirmFresh) AlertDialog(onDismissRequest = { confirmFresh = false }, title = { Text("Start with an empty wallet?") },
        text = { DialogText("Items synced from your other devices can't be recovered without the code.") },
        confirmButton = { TextButton(onClick = { confirmFresh = false; error = null; scope.launch { shares.removeKeys(account); if (sync.deleteRemote(account)) onFresh() else error = "Couldn't start fresh. Check your internet connection and try again." } }) { Text("Start fresh", color = LocalPalette.current.danger) } },
        dismissButton = { TextButton(onClick = { confirmFresh = false }) { Text("Cancel") } })
}

// MARK: sign-in methods (account linking)

@Composable
fun SignInMethods(account: AccountStore, google: GoogleAuthorizer,
                  row: @Composable (ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                  section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    val scope = rememberCoroutineScope(); val ink = LocalContentColor.current
    var addPw by remember { mutableStateOf(false) }; var remove by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(account.session?.uid) { account.refreshProviders() }
    val all = listOf(Triple("google.com", "Google", Icons.Rounded.AccountCircle), Triple("password", "Email & password", Icons.Rounded.Mail), Triple("apple.com", "Apple", Icons.Rounded.PhoneIphone))
    section("Sign-in methods") {
        all.forEach { (id, name, icon) ->
            val linked = id in account.providers
            if (id == "apple.com" && !linked) return@forEach   // Apple can only be added from an Apple device
            if (id == "google.com" && !linked && !google.available) return@forEach
            row(icon, name, ink, {
                when {
                    linked && account.providers.size > 1 -> TextButton(onClick = { remove = id }) { Text("Remove", color = LocalPalette.current.danger) }
                    linked -> Text("Connected", color = Dim, fontSize = 13.sp)
                    else -> TextButton(enabled = !account.busy, modifier = Modifier.testTag("link.$id"), onClick = {
                        if (id == "google.com") scope.launch { account.linkGoogle(google) } else addPw = true }) { Text("Add") }
                }
            }, null)
        }
        (account.linkMessage)?.let { Text(it, fontSize = 12.sp, color = ink.copy(alpha = 0.7f)) }
        Text("Connect more ways to sign in. They all open the same wallet, on any device.", fontSize = 12.sp, color = Dim, modifier = Modifier.padding(vertical = 8.dp))
    }
    if (addPw) {
        var email by remember { mutableStateOf(account.session?.email ?: "") }; var pw by remember { mutableStateOf("") }; var pw2 by remember { mutableStateOf("") }
        var err by remember { mutableStateOf<String?>(null) }
        AlertDialog(onDismissRequest = { addPw = false }, title = { Text("Email & password") }, text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(email, { email = it }, label = { Text("Email") }, singleLine = true)
                OutlinedTextField(pw, { pw = it }, label = { Text("New password") }, singleLine = true, visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation())
                OutlinedTextField(pw2, { pw2 = it }, label = { Text("Confirm password") }, singleLine = true, visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation())
                Text("At least 8 characters with letters and numbers.", fontSize = 12.sp)
                err?.let { Text(it, color = LocalPalette.current.warning) }
            }
        }, confirmButton = { TextButton(enabled = pw.isNotEmpty() && !account.busy, onClick = {
            when { !Validation.email(email) -> err = "Enter a valid email address."
                !Validation.password(pw) -> err = "Password needs 8+ characters with letters and numbers."
                pw != pw2 -> err = "Passwords don't match."
                else -> scope.launch { err = account.linkPassword(email.trim().lowercase(), pw); if (err == null) addPw = false } }
        }) { Text("Add") } }, dismissButton = { TextButton(onClick = { addPw = false }) { Text("Cancel") } })
    }
    remove?.let { id -> AlertDialog(onDismissRequest = { remove = null }, title = { Text("Remove this sign-in method?") },
        confirmButton = { TextButton(onClick = { remove = null; scope.launch { account.unlink(id) } }) { Text("Remove", color = LocalPalette.current.danger) } },
        dismissButton = { TextButton(onClick = { remove = null }) { Text("Cancel") } }) }
}
