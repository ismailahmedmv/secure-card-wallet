package com.picad.securecardwallet

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.json.JSONObject

object RecoveryCode {
    const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    fun generate(rng: SecureRandom = SecureRandom()): String =
        (0 until 24).map { ALPHABET[rng.nextInt(32)] }.chunked(4).joinToString("-") { it.joinToString("") }
    fun normalize(s: String): String = s.uppercase().map { when (it) { 'O' -> '0'; 'I', 'L' -> '1'; else -> it } }.filter { it in ALPHABET }.joinToString("")
    fun isValid(s: String) = normalize(s).length == 24
}

class BackupException(msg: String) : Exception(msg)

@Serializable data class BackupPayload(val version: Int = 1, val items: List<VaultItem>, val createdAt: Long, val device: String = "Android")
@Serializable data class BackupEnvelope(val format: String = "securecardwallet-backup", val version: Int = 1, val uid: String, val createdAt: Long, val itemCount: Int, val salt: String, val box: String)

/**
 * iPhone and Android use the same backup file but write it differently: iPhone has "bankCard" for the kind, capital
 * letters in ids and dates with fractions. This reads both. What Android and Windows write is unchanged.
 */
private object EitherFormat {
    /** 0 when it is missing, so one odd item can't block the whole restore. */
    private fun millis(e: JsonElement?) = JsonPrimitive((e as? JsonPrimitive)?.doubleOrNull?.toLong() ?: 0L)
    private fun JsonObject.with(vararg p: Pair<String, JsonElement>) = JsonObject(this + p)
    fun envelope(e: JsonElement) = e.jsonObject.with("createdAt" to millis(e.jsonObject["createdAt"]))
    fun payload(e: JsonElement) = envelope(e).with("items" to JsonArray(e.jsonObject.getValue("items").jsonArray.map { item(it.jsonObject) }))
    private fun item(o: JsonObject): JsonObject {
        val kind = o.getValue("kind").jsonPrimitive.content
        return o.with("id" to JsonPrimitive(o.getValue("id").jsonPrimitive.content.lowercase()),
            "kind" to JsonPrimitive(PortableItem.kindOf(kind)?.name ?: kind), "updated" to millis(o["updated"]))
    }
}

object BackupCrypto {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray, len: Int = 32): ByteArray {
        val mac = Mac.getInstance("HmacSHA256"); mac.init(SecretKeySpec(salt, "HmacSHA256"))
        val prk = mac.doFinal(ikm)
        mac.init(SecretKeySpec(prk, "HmacSHA256"))
        var t = ByteArray(0); val out = java.io.ByteArrayOutputStream(); var i = 1
        while (out.size() < len) { mac.update(t); mac.update(info); mac.update(i.toByte()); t = mac.doFinal(); out.write(t); i++ }
        return out.toByteArray().copyOf(len)
    }
    private fun key(code: String, salt: ByteArray) = SecretKeySpec(hkdf(RecoveryCode.normalize(code).toByteArray(), salt, "securecardwallet-backup-v1".toByteArray()), "AES")

    fun seal(items: List<VaultItem>, code: String, uid: String, now: Long = System.currentTimeMillis()): ByteArray {
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val nonce = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, key(code, salt), GCMParameterSpec(128, nonce))
        val box = nonce + c.doFinal(json.encodeToString(BackupPayload.serializer(), BackupPayload(items = items, createdAt = now)).toByteArray())
        val b64 = Base64.getEncoder()
        return json.encodeToString(BackupEnvelope.serializer(), BackupEnvelope(uid = uid, createdAt = now, itemCount = items.size, salt = b64.encodeToString(salt), box = b64.encodeToString(box))).toByteArray()
    }
    fun envelope(data: ByteArray): BackupEnvelope = runCatching { json.decodeFromJsonElement(BackupEnvelope.serializer(), EitherFormat.envelope(json.parseToJsonElement(data.decodeToString()))) }.getOrElse { throw BackupException("The backup file is damaged.") }
    fun open(data: ByteArray, code: String): BackupPayload {
        val env = envelope(data)
        val d = Base64.getDecoder(); val box = d.decode(env.box)
        val plain = try {
            val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, key(code, d.decode(env.salt)), GCMParameterSpec(128, box, 0, 12))
            c.doFinal(box, 12, box.size - 12)
        } catch (e: Exception) { throw BackupException("That recovery code doesn't match this backup.") }
        return runCatching { json.decodeFromJsonElement(BackupPayload.serializer(), EitherFormat.payload(json.parseToJsonElement(plain.decodeToString()))) }.getOrElse { throw BackupException("This backup can't be read by this version of the app.") }
    }
}

interface BackupProvider { val name: String; suspend fun upload(uid: String, data: ByteArray); suspend fun download(uid: String): ByteArray?; suspend fun delete(uid: String) }

class DriveBackupProvider(private val auth: GoogleAuthorizer, private val interactive: () -> Boolean = { false }) : BackupProvider {
    override val name = "Google Drive"
    private val api = "https://www.googleapis.com"
    private fun fileName(uid: String) = "scw-$uid.scwbackup"
    private suspend fun token() = auth.accessToken(interactive()) ?: throw BackupException("Connect Google Drive in Settings first.")
    private fun find(t: String, uid: String): String? {
        val q = java.net.URLEncoder.encode("name='${fileName(uid)}' and trashed=false", "UTF-8")
        val r = Http.call("GET", "$api/drive/v3/files?spaces=appDataFolder&fields=files(id)&q=$q", headers = mapOf("Authorization" to "Bearer $t"))
        if (r.code >= 400) throw BackupException("Google Drive error (${r.code}).")
        val files = JSONObject(r.body).optJSONArray("files") ?: return null
        return if (files.length() > 0) files.getJSONObject(0).getString("id") else null
    }
    override suspend fun upload(uid: String, data: ByteArray) { val t = token(); withContext(Dispatchers.IO) {
        val id = find(t, uid)
        val r = if (id != null) Http.call("PATCH", "$api/upload/drive/v3/files/$id?uploadType=media", data, mapOf("Authorization" to "Bearer $t", "Content-Type" to "application/octet-stream"))
        else {
            val b = "scwboundary"; val meta = JSONObject().put("name", fileName(uid)).put("parents", org.json.JSONArray().put("appDataFolder")).toString()
            val body = "--$b\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n--$b\r\nContent-Type: application/octet-stream\r\n\r\n".toByteArray() + data + "\r\n--$b--".toByteArray()
            Http.call("POST", "$api/upload/drive/v3/files?uploadType=multipart", body, mapOf("Authorization" to "Bearer $t", "Content-Type" to "multipart/related; boundary=$b"))
        }
        if (r.code >= 400) throw BackupException("Google Drive upload failed (${r.code}).")
    } }
    override suspend fun download(uid: String): ByteArray? { val t = token(); return withContext(Dispatchers.IO) {
        val id = find(t, uid) ?: return@withContext null
        val c = java.net.URL("$api/drive/v3/files/$id?alt=media").openConnection() as java.net.HttpURLConnection
        c.setRequestProperty("Authorization", "Bearer $t")
        if (c.responseCode >= 400) throw BackupException("Google Drive download failed (${c.responseCode}).")
        c.inputStream.use { it.readBytes() }
    } }
    override suspend fun delete(uid: String) { val t = token(); withContext(Dispatchers.IO) { find(t, uid)?.let { Http.call("DELETE", "$api/drive/v3/files/$it", headers = mapOf("Authorization" to "Bearer $t")) } } }
}

class BackupManager(private val prefs: Prefs, val drive: BackupProvider) {
    var driveOn by mutableStateOf(prefs.getBoolean("drive.on", false)); private set
    var status by mutableStateOf(""); var busy by mutableStateOf(false)
    var lastBackup by mutableStateOf(prefs.getLong("backup.last", 0L)); private set
    fun setDrive(on: Boolean) { driveOn = on; prefs.edit().putBoolean("drive.on", on).apply() }

    /** Null only when there is no backup. Throws when that can't be checked. */
    suspend fun findExisting(uid: String): ByteArray? = drive.download(uid)

    /** Every backup except "Back up now". A device that just joined a synced wallet waits for its items first, so its almost empty wallet
     *  can't replace a fuller backup. */
    suspend fun autoBackup(store: VaultStore, account: AccountStore, sync: SyncManager): Boolean {
        if (sync.awaitsFirstSync(account)) { status = "Automatic backup starts after the first sync on this device."; return false }
        return backupNow(store, account)
    }

    suspend fun backupNow(store: VaultStore, account: AccountStore): Boolean {
        val s = account.session ?: return false; val code = account.recoveryCode ?: return false
        if (!driveOn) { status = "Turn on Google Drive backup first."; return false }
        // The vault didn't open this time, so what's here may be incomplete and must not replace a good backup.
        if (store.unreadable) { status = "Backup is paused because this device couldn't open its saved items. Restart the app to turn it on again."; return false }
        busy = true
        return try {
            val data = withContext(Dispatchers.Default) { BackupCrypto.seal(store.items, code, s.uid) }
            drive.upload(s.uid, data)
            lastBackup = System.currentTimeMillis(); prefs.edit().putLong("backup.last", lastBackup).apply()
            status = "Backed up to ${drive.name}"; true
        } catch (e: Exception) { status = e.message ?: "Backup failed."; false } finally { busy = false }
    }

    suspend fun restore(store: VaultStore, account: AccountStore, code: String? = null): String {
        val s = account.session ?: throw BackupException("Sign in first.")
        val data = drive.download(s.uid) ?: throw BackupException("No backup found in ${drive.name}.")
        val payload = withContext(Dispatchers.Default) { BackupCrypto.open(data, code ?: account.recoveryCode ?: "") }
        val (added, _) = store.merge(payload.items)
        return "Restored ${payload.items.size} items ($added new)."
    }
}
