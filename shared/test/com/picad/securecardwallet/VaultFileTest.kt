package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import javax.crypto.spec.SecretKeySpec

class VaultFileTest {
    private val dir = Files.createTempDirectory("vault").toFile()
    private val file = File(dir, "vault.sealed")
    private fun sealer(b: Int) = AesGcm(SecretKeySpec(ByteArray(32) { b.toByte() }, "AES"))
    private fun copies() = dir.listFiles()!!.filter { it.name.startsWith("vault.sealed.unreadable-") }

    @Test fun anUnreadableVaultIsKeptWhenSavingAgain() {
        VaultStore(file, sealer(1)).upsert(VaultItem(kind = ItemKind.NOTE, title = "old")); val old = file.readBytes()
        val s = VaultStore(file, sealer(2))
        assertTrue(s.unreadable); assertTrue(s.items.isEmpty()); assertArrayEquals(old, file.readBytes())
        s.upsert(VaultItem(kind = ItemKind.NOTE, title = "new")); s.upsert(VaultItem(kind = ItemKind.NOTE, title = "newer"))
        assertArrayEquals(old, copies().single().readBytes())
        VaultStore(file, sealer(2)).let { assertFalse(it.unreadable); assertEquals(2, it.items.size) }
        s.eraseAll(); assertTrue(copies().isEmpty())
    }
}
