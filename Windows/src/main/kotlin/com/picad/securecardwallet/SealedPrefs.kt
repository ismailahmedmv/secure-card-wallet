package com.picad.securecardwallet

import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE
import java.nio.file.StandardOpenOption.TRUNCATE_EXISTING
import java.nio.file.StandardOpenOption.WRITE
import java.security.SecureRandom
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Base64
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

/**
 * All settings plus the vault key, in one protected file. They stay together on purpose: deleting the file to get rid of
 * the PIN also loses the key, so the vault can't be read either.
 */
class SealedPrefs private constructor(
    private val file: File, private val protector: KeyProtector, private val key: ByteArray,
    private val values: MutableMap<String, Any>,
    /** True when old files couldn't be read and were set aside, so this is a fresh start. */
    val recoveredFromDamage: Boolean,
) : Prefs {
    val vaultKey: SecretKey = SecretKeySpec(key, "AES")

    @Synchronized override fun getString(key: String, default: String?) = values[key] as? String ?: default
    @Synchronized override fun getBoolean(key: String, default: Boolean) = values[key] as? Boolean ?: default
    @Synchronized override fun getLong(key: String, default: Long) = values[key] as? Long ?: default
    override fun edit(): Prefs.Editor = Edit()

    private inner class Edit : Prefs.Editor {
        private val changes = LinkedHashMap<String, Any?>()   // null = remove
        override fun putString(key: String, value: String?) = apply { changes[key] = value }
        override fun putBoolean(key: String, value: Boolean) = apply { changes[key] = value }
        override fun putLong(key: String, value: Long) = apply { changes[key] = value }
        override fun remove(key: String) = apply { changes[key] = null }
        override fun apply() { commit() }
        // As on Android, the change counts in memory even if saving fails; the next save includes it.
        override fun commit(): Boolean = synchronized(this@SealedPrefs) {
            changes.forEach { (k, v) -> if (v == null) values.remove(k) else values[k] = v }
            runCatching { save() }.isSuccess
        }
    }

    private fun save() {
        val json = JSONObject().put("version", 1).put("key", Base64.getEncoder().encodeToString(key)).put("values", JSONObject(values as Map<*, *>))
        val data = ByteBuffer.wrap(protector.protect(json.toString().encodeToByteArray()))
        val tmp = File(file.parentFile, file.name + ".tmp").toPath()
        FileChannel.open(tmp, CREATE, TRUNCATE_EXISTING, WRITE).use { c -> while (data.hasRemaining()) c.write(data); c.force(true) }
        Files.move(tmp, file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
    }

    companion object {
        const val SETTINGS = "settings.sealed"
        const val VAULT = "vault.sealed"

        /** Throws if the files can't be read from disk, moved or saved: going on would risk a vault without its key. */
        fun open(dir: File, protector: KeyProtector): SealedPrefs {
            Files.createDirectories(dir.toPath())
            val file = File(dir, SETTINGS)
            if (file.exists()) {
                val data = file.readBytes()   // outside the try: a locked file isn't a damaged one
                try { return parse(file, protector, protector.unprotect(data)) } catch (e: Exception) { }
            }
            val old = listOf(file, File(dir, VAULT)).filter { it.exists() }
            setAside(dir, old)
            val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
            // Saved before anyone can use the key.
            return SealedPrefs(file, protector, key, HashMap(), old.isNotEmpty()).also {
                try { it.save() } catch (e: Exception) { throw IOException("Couldn't save the settings in $dir.", e) }
            }
        }

        private fun parse(file: File, protector: KeyProtector, plain: ByteArray): SealedPrefs {
            val json = JSONObject(plain.decodeToString())
            val key = Base64.getDecoder().decode(json.getString("key"))
            require(key.size == 32)
            val saved = json.getJSONObject("values"); val values = HashMap<String, Any>()
            // Small numbers come back as Int.
            saved.keySet().forEach { k -> val v = saved.get(k); values[k] = if (v is Number) v.toLong() else v }
            return SealedPrefs(file, protector, key, values, false)
        }

        private fun setAside(dir: File, files: List<File>) {
            if (files.isEmpty()) return
            val base = ".unreadable-" + LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss"))
            val suffix = generateSequence(1) { it + 1 }.map { if (it == 1) base else "$base-$it" }
                .first { s -> listOf(SETTINGS, VAULT).none { File(dir, it + s).exists() } }
            files.forEach { Files.move(it.toPath(), File(dir, it.name + suffix).toPath()) }   // fails rather than overwrites
        }
    }
}
