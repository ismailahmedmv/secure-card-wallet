package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.spec.SecretKeySpec

class SealedPrefsTest {
    @get:Rule val tmp = TemporaryFolder()
    private val dir get() = tmp.root
    private val settings get() = File(dir, "settings.sealed")
    private val vault get() = File(dir, "vault.sealed")

    private class FakeProtector(fill: Int) : KeyProtector {
        private val aes = AesGcm(SecretKeySpec(ByteArray(32) { fill.toByte() }, "AES"))
        var broken = false
        override fun protect(plain: ByteArray): ByteArray { check(!broken); return aes.seal(plain) }
        override fun unprotect(data: ByteArray) = aes.open(data)
    }
    private val mine = FakeProtector(1)
    private fun open(p: KeyProtector = mine) = SealedPrefs.open(dir, p)
    private fun aside(name: String) = dir.listFiles()!!.filter { it.name.startsWith("$name.unreadable-") }

    @Test fun roundTripAndReopen() {
        val a = open()
        assertFalse(a.recoveredFromDamage)
        assertTrue(a.edit().putString("s", "héllo \"x\"").putString("digits", "123").putBoolean("b", true).putLong("small", 5).commit())
        a.edit().putLong("later", 7).apply()
        listOf(a, open()).forEach {
            assertEquals("héllo \"x\"", it.getString("s", null)); assertEquals("123", it.getString("digits", null))
            assertTrue(it.getBoolean("b", false)); assertEquals(5, it.getLong("small", 0)); assertEquals(7, it.getLong("later", 0))
            assertArrayEquals(a.vaultKey.encoded, it.vaultKey.encoded); assertFalse(it.recoveredFromDamage)
        }
        assertEquals(32, a.vaultKey.encoded.size)
    }
    @Test fun keyIsSavedBeforeAnySetting() = assertArrayEquals(open().vaultKey.encoded, open().vaultKey.encoded)
    @Test fun fileShowsNothingReadable() {
        open().edit().putString("name", "visible?").commit()
        assertFalse(settings.readBytes().toString(Charsets.ISO_8859_1).contains("visible?"))
    }
    @Test fun nullAndRemoveDelete() {
        val a = open(); a.edit().putString("x", "1").putString("y", "2").commit()
        a.edit().putString("x", null).remove("y").commit()
        listOf(a, open()).forEach { assertNull(it.getString("x", null)); assertEquals("d", it.getString("y", "d")) }
    }
    @Test fun longsKeepTheirPrecision() {
        val big = listOf(Long.MAX_VALUE, Long.MIN_VALUE, (1L shl 53) + 1, Int.MAX_VALUE + 1L)
        open().edit().apply { big.forEachIndexed { i, v -> putLong("n$i", v) } }.commit()
        val b = open(); big.forEachIndexed { i, v -> assertEquals(v, b.getLong("n$i", 0)) }
    }
    @Test fun wrongProtectorSetsFilesAsideUntouched() {
        val a = open(); vault.writeText("cards"); val before = settings.readBytes()
        val b = open(FakeProtector(2))
        assertTrue(b.recoveredFromDamage); assertFalse(a.vaultKey.encoded.contentEquals(b.vaultKey.encoded))
        assertFalse(vault.exists())
        assertEquals("cards", aside("vault.sealed").single().readText())
        assertArrayEquals(before, aside("settings.sealed").single().readBytes())
        assertTrue(aside("vault.sealed").single().name.matches(Regex("""vault\.sealed\.unreadable-\d{8}-\d{6}""")))
    }
    @Test fun deletedSettingsMeansNewKeyAndVaultAside() {
        val a = open(); a.edit().putString("pin.hash", "h").commit(); vault.writeText("cards"); assertTrue(settings.delete())
        val b = open()
        assertTrue(b.recoveredFromDamage); assertNull(b.getString("pin.hash", null))
        assertFalse(a.vaultKey.encoded.contentEquals(b.vaultKey.encoded))
        assertFalse(vault.exists()); assertEquals("cards", aside("vault.sealed").single().readText())
        assertFalse(open().recoveredFromDamage)
    }
    @Test fun damageTwiceKeepsBothCopies() {
        listOf("one", "two").forEach { settings.writeText("bad $it"); vault.writeText(it); assertTrue(open().recoveredFromDamage) }
        assertEquals(setOf("one", "two"), aside("vault.sealed").map { it.readText() }.toSet())
        assertEquals(setOf("bad one", "bad two"), aside("settings.sealed").map { it.readText() }.toSet())
    }
    @Test fun validFileWithoutAKeyIsDamage() {
        settings.writeBytes(mine.protect("""{"values":{}}""".encodeToByteArray()))
        assertTrue(open().recoveredFromDamage)
    }
    @Test fun leftoverTempFilesAreNotData() {
        File(dir, "settings.sealed.tmp").writeText("half"); File(dir, "vault.sealed.tmp").writeText("half")
        assertFalse(open().recoveredFromDamage)
    }
    @Test fun failedSaveReturnsFalseAndKeepsTheOldFile() {
        val p = FakeProtector(1); val a = open(p); a.edit().putLong("n", 1).commit()
        p.broken = true
        assertFalse(a.edit().putLong("n", 2).commit()); a.edit().putLong("n", 3).apply()
        assertEquals(3, a.getLong("n", 0)); assertEquals(1, open().getLong("n", 0))
        p.broken = false
        assertTrue(a.edit().commit()); assertEquals(3, open().getLong("n", 0))
    }
}
