package com.picad.securecardwallet

import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

interface Sealer { fun seal(plain: ByteArray): ByteArray; fun open(data: ByteArray): ByteArray }

class AesGcm(private val key: SecretKey) : Sealer {
    override fun seal(plain: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, key)
        return c.iv + c.doFinal(plain)
    }
    override fun open(data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
        return c.doFinal(data, 12, data.size - 12)
    }
}

class VaultStore(private val file: File?, private val sealer: Sealer?, seed: Boolean = false, private val prefs: Prefs? = null) {
    var items by mutableStateOf(listOf<VaultItem>()); private set
    private val tombSer = kotlinx.serialization.builtins.MapSerializer(String.serializer(), Long.serializer())
    /** id → deletion time (ms), uploaded to sync then cleared. */
    var tombstones: Map<String, Long> by mutableStateOf(prefs?.getString("sync.tombstones", null)?.let { runCatching { Json.decodeFromString(tombSer, it) }.getOrNull() } ?: emptyMap()); private set
    private fun saveTombs() { prefs?.edit()?.putString("sync.tombstones", Json.encodeToString(tombSer, tombstones))?.apply() }
    /** Items brought back from a backup and not synced yet: they win over an earlier deletion on another device. */
    var restored: Set<String> = prefs?.getString("sync.restored", null)?.split(',')?.filter { it.isNotEmpty() }?.toSet() ?: emptySet(); private set
    private fun setRestored(ids: Set<String>) { restored = ids; prefs?.edit()?.putString("sync.restored", ids.joinToString(","))?.apply() }
    /** Called once they are synced. Takes over the new times they were [uploaded] with. */
    fun clearRestored(ids: Set<String>, uploaded: List<PortableItem> = emptyList()) {
        if (ids.isEmpty()) return
        val times = uploaded.filter { it.id in ids }.associate { it.id to it.updated }
        items = items.map { i -> times[i.id]?.takeIf { it > i.updated }?.let { i.copy(updated = it) } ?: i }
        setRestored(restored - ids); save()
    }
    fun clearTombstones(ids: Set<String>) { if (ids.isEmpty()) return; tombstones = tombstones - ids; saveTombs() }
    /** Apply changes pulled from sync without touching `updated`. */
    fun applySync(upserts: List<VaultItem>, removing: Set<String>) {
        val map = items.associateBy { it.id }.toMutableMap(); removing.forEach { map.remove(it) }; upserts.forEach { map[it.id] = it }
        items = map.values.toList(); tombstones = tombstones - upserts.map { it.id }.toSet(); saveTombs(); save()
    }
    private val json = Json { ignoreUnknownKeys = true }
    private val ser = ListSerializer(VaultItem.serializer())

    init { load(); if (seed && items.isEmpty()) { items = DemoData.items; save() } }

    fun itemsOf(kind: ItemKind) = items.filter { it.kind == kind }.sortedWith(compareBy<VaultItem>({ !it.favorite }, { it.title.lowercase() }))
    /** Bank cards that have expired or will soon, the oldest date first. */
    val expiring get() = items.filter { it.kind == ItemKind.BANK_CARD && CardLogic.expiryStatus(it.expiry) in setOf(ExpiryStatus.SOON, ExpiryStatus.EXPIRED) }.sortedBy { CardLogic.lastMonth(it.expiry) }
    val reminders = ExpiryReminders(prefs)

    fun upsert(item: VaultItem) {
        val n = item.copy(updated = System.currentTimeMillis())
        items = if (items.any { it.id == n.id }) items.map { if (it.id == n.id) n else it } else items + n
        save()
    }
    fun delete(item: VaultItem) { items = items.filterNot { it.id == item.id }; tombstones = tombstones + (item.id to System.currentTimeMillis()); saveTombs(); save() }
    /** Wipes this device only (sign-out, account deletion): the synced copy stays. */
    fun eraseAll() { items = emptyList(); tombstones = emptyMap(); saveTombs(); setRestored(emptySet()); deleteOldCopies(); save() }
    /** "Erase all data": deletes every item the way a single delete does, so sync doesn't bring them back. */
    fun deleteAll() {
        val now = System.currentTimeMillis()
        tombstones = tombstones + items.associate { it.id to now }; items = emptyList(); saveTombs(); setRestored(emptySet()); deleteOldCopies(); save()
    }
    /** Merge restored items by id; the newest `updated` wins. A backup from an older version has no account numbers, so ours stay. Returns (added, updated). */
    fun merge(incoming: List<VaultItem>): Pair<Int, Int> {
        var added = 0; var updated = 0; val back = mutableSetOf<String>()
        val map = items.associateBy { it.id }.toMutableMap()
        incoming.forEach { n -> val o = map[n.id]
            if (o == null) { map[n.id] = n; added++; back += n.id } else if (n.updated > o.updated) { map[n.id] = n.copy(account = n.account.ifEmpty { o.account }); updated++ } }
        items = map.values.toList(); tombstones = tombstones - back; saveTombs(); setRestored(restored + back); save(); return added to updated
    }

    /** The saved vault is there but couldn't be opened. The first save then keeps it as a copy instead of replacing it. */
    var unreadable = false; private set
    private var keepOld = false

    private fun load() {
        val f = file ?: return; val s = sealer ?: return
        if (!f.exists()) return
        runCatching { items = json.decodeFromString(ser, s.open(f.readBytes()).decodeToString()) }.onFailure { unreadable = true; keepOld = true }
    }
    /** The last change is only in memory, for example because the device is full. [retrySave] tries again. */
    var saveFailed by mutableStateOf(false); private set
    fun retrySave() { if (saveFailed) save() }
    private fun deleteOldCopies() { keepOld = false; file?.let { f -> f.parentFile?.listFiles { c -> c.name.startsWith(f.name + ".unreadable-") }?.forEach { it.delete() } } }
    private fun save() {
        val f = file ?: return; val s = sealer ?: return
        saveFailed = try { write(f, s); false } catch (_: Exception) { true }
    }
    private fun write(f: File, s: Sealer) {
        val tmp = File(f.parentFile, f.name + ".tmp")
        tmp.writeBytes(s.seal(json.encodeToString(ser, items).encodeToByteArray()))
        if (keepOld && f.exists()) Files.move(f.toPath(), File(f.parentFile, "${f.name}.unreadable-${System.currentTimeMillis()}").toPath())
        keepOld = false
        // One step, so a crash can't leave the vault missing (renameTo can't replace a file on Windows).
        Files.move(tmp.toPath(), f.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    }
}

/** [LockManager.timesLeft], for the screens that hide what was revealed when the app is left. */
val LocalTimesLeft = compositionLocalOf { 0 }

/** [uptime]: milliseconds since the device started, including sleep. */
class LockManager(private val prefs: Prefs, private val uptime: () -> Long) {
    var unlocked by mutableStateOf(false)
    /** "Change PIN" is open. The old PIN keeps working until the new one is confirmed. */
    var changingPin by mutableStateOf(false)
    private val limiter = PinLimiter(object : LongStore {
        override fun get(key: String) = prefs.getLong(key, 0)
        // Saved before the result is shown, so closing the app right after a miss doesn't lose it.
        override fun put(values: Map<String, Long>) { prefs.edit().apply { values.forEach { (k, v) -> putLong(k, v) } }.commit() }
    }, uptime)
    var failed by mutableIntStateOf(limiter.failed); private set
    fun secondsLeft() = limiter.secondsLeft()
    private fun clearFailures() { limiter.reset(); failed = 0 }
    fun unlockedByBiometrics() { clearFailures(); unlocked = true }
    var biometricEnabled by mutableStateOf(prefs.getBoolean("bio", true))
        private set
    /** 4 or 6. A PIN from before there was a choice has 4 digits and nothing saved here. */
    val pinLength get() = if (prefs.getLong("pin.length", 4) == 6L) 6 else 4
    val hasPin get() = prefs.getString("pin.hash", null) != null
    private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)

    fun setBiometric(on: Boolean) { biometricEnabled = on; prefs.edit().putBoolean("bio", on).apply() }
    fun setPin(pin: String) {
        val salt = PinHasher.newSalt()
        prefs.edit().putString("pin.salt", b64(salt)).putString("pin.hash", b64(PinHasher.hash(pin, salt))).putLong("pin.length", pin.length.toLong()).apply()
        clearFailures()
    }
    fun verify(pin: String): Boolean {
        if (secondsLeft() > 0) return false
        val salt = prefs.getString("pin.salt", null) ?: return false
        val ok = b64(PinHasher.hash(pin, Base64.getDecoder().decode(salt))) == prefs.getString("pin.hash", null)
        if (ok) clearFailures() else { limiter.miss(); failed = limiter.failed }
        return ok
    }
    fun resetPin() { prefs.edit().remove("pin.salt").remove("pin.hash").remove("pin.length").apply() }
    fun lock() { unlocked = false; changingPin = false }

    private var leftAt: Long? = null
    /** Goes up each time the app leaves the screen, so that what was revealed is hidden again. */
    var timesLeft by mutableIntStateOf(0); private set
    /** The app left the screen. It stays open for people who come back soon. */
    fun leave() { leftAt = uptime(); timesLeft++ }
    /** The app is on screen again. Locks it after [AWAY_LIMIT_MS], and returns whether it did. */
    fun comeBack(): Boolean {
        val left = leftAt ?: return false
        leftAt = null
        return (uptime() - left >= AWAY_LIMIT_MS).also { if (it) lock() }
    }
    companion object { const val AWAY_LIMIT_MS = 5 * 60_000L }
}
