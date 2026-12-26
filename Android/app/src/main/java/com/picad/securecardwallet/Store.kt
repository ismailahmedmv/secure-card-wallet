package com.picad.securecardwallet

import android.content.SharedPreferences
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.File
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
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

object KeystoreKey {
    private const val ALIAS = "scw.key"
    fun getOrCreate(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        kg.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        return kg.generateKey()
    }
}

class VaultStore(private val file: File?, private val sealer: Sealer?, seed: Boolean = false, private val prefs: SharedPreferences? = null) {
    var items by mutableStateOf(listOf<VaultItem>()); private set
    private val tombSer = kotlinx.serialization.builtins.MapSerializer(String.serializer(), Long.serializer())
    /** id → deletion time (ms), uploaded to sync then cleared. */
    var tombstones: Map<String, Long> by mutableStateOf(prefs?.getString("sync.tombstones", null)?.let { runCatching { Json.decodeFromString(tombSer, it) }.getOrNull() } ?: emptyMap()); private set
    private fun saveTombs() { prefs?.edit()?.putString("sync.tombstones", Json.encodeToString(tombSer, tombstones))?.apply() }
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
    val expiringCount get() = items.count { it.kind == ItemKind.BANK_CARD && CardLogic.expiryStatus(it.expiry) in setOf(ExpiryStatus.SOON, ExpiryStatus.EXPIRED) }

    fun upsert(item: VaultItem) {
        val n = item.copy(updated = System.currentTimeMillis())
        items = if (items.any { it.id == n.id }) items.map { if (it.id == n.id) n else it } else items + n
        save()
    }
    fun delete(item: VaultItem) { items = items.filterNot { it.id == item.id }; tombstones = tombstones + (item.id to System.currentTimeMillis()); saveTombs(); save() }
    fun eraseAll() { items = emptyList(); tombstones = emptyMap(); saveTombs(); save() }
    /** Merge restored items by id; the newest `updated` wins. Returns (added, updated). */
    fun merge(incoming: List<VaultItem>): Pair<Int, Int> {
        var added = 0; var updated = 0
        val map = items.associateBy { it.id }.toMutableMap()
        incoming.forEach { n -> val o = map[n.id]
            if (o == null) { map[n.id] = n; added++ } else if (n.updated > o.updated) { map[n.id] = n; updated++ } }
        items = map.values.toList(); save(); return added to updated
    }

    private fun load() {
        val f = file ?: return; val s = sealer ?: return
        if (!f.exists()) return
        runCatching { items = json.decodeFromString(ser, s.open(f.readBytes()).decodeToString()) }
    }
    private fun save() {
        val f = file ?: return; val s = sealer ?: return
        val tmp = File(f.parentFile, f.name + ".tmp")
        tmp.writeBytes(s.seal(json.encodeToString(ser, items).encodeToByteArray()))
        if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
    }
}

class LockManager(private val prefs: SharedPreferences) {
    var unlocked by mutableStateOf(false)
    private val limiter = PinLimiter(object : LongStore {
        override fun get(key: String) = prefs.getLong(key, 0)
        // Saved before the result is shown, so closing the app right after a miss doesn't lose it.
        override fun put(values: Map<String, Long>) { prefs.edit().apply { values.forEach { (k, v) -> putLong(k, v) } }.commit() }
    }, SystemClock::elapsedRealtime)
    var failed by mutableIntStateOf(limiter.failed); private set
    fun secondsLeft() = limiter.secondsLeft()
    private fun clearFailures() { limiter.reset(); failed = 0 }
    fun unlockedByBiometrics() { clearFailures(); unlocked = true }
    var biometricEnabled by mutableStateOf(prefs.getBoolean("bio", true))
        private set
    val hasPin get() = prefs.getString("pin.hash", null) != null
    private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)

    fun setBiometric(on: Boolean) { biometricEnabled = on; prefs.edit().putBoolean("bio", on).apply() }
    fun setPin(pin: String) {
        val salt = PinHasher.newSalt()
        prefs.edit().putString("pin.salt", b64(salt)).putString("pin.hash", b64(PinHasher.hash(pin, salt))).apply()
        clearFailures()
    }
    fun verify(pin: String): Boolean {
        if (secondsLeft() > 0) return false
        val salt = prefs.getString("pin.salt", null) ?: return false
        val ok = b64(PinHasher.hash(pin, Base64.getDecoder().decode(salt))) == prefs.getString("pin.hash", null)
        if (ok) clearFailures() else { limiter.miss(); failed = limiter.failed }
        return ok
    }
    fun resetPin() { prefs.edit().remove("pin.salt").remove("pin.hash").apply() }
    fun lock() { unlocked = false }
}
