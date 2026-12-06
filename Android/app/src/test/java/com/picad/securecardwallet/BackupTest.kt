package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class BackupTest {
    @Test fun recoveryCodeFormat() {
        val c = RecoveryCode.generate()
        assertEquals(29, c.length); assertTrue(RecoveryCode.isValid(c))
        assertEquals("01", RecoveryCode.normalize("oi"))
    }
    @Test fun hkdfRfc5869Case1() {
        fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        val okm = BackupCrypto.hkdf(hex("0b".repeat(22)), hex("000102030405060708090a0b0c"), hex("f0f1f2f3f4f5f6f7f8f9"), 42)
        assertArrayEquals(hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"), okm)
    }
    @Test fun roundTripAndWrongCode() {
        val code = RecoveryCode.generate()
        val items = listOf(VaultItem(kind = ItemKind.BANK_CARD, title = "Visa", number = "4111111111111111"))
        val data = BackupCrypto.seal(items, code, "u1")
        assertEquals(items, BackupCrypto.open(data, code.lowercase()).items)
        assertEquals(1, BackupCrypto.envelope(data).itemCount)
        try { BackupCrypto.open(data, RecoveryCode.generate()); fail() } catch (e: BackupException) { assertTrue(e.message!!.contains("doesn't match")) }
    }
    @Test fun mergeNewestWins() {
        val s = VaultStore(null, null)
        val a = VaultItem(id = "1", kind = ItemKind.NOTE, title = "old", updated = 1)
        s.merge(listOf(a)); val (added, updated) = s.merge(listOf(a.copy(title = "new", updated = 2), VaultItem(id = "2", kind = ItemKind.NOTE)))
        assertEquals(1, added); assertEquals(1, updated); assertEquals("new", s.items.first { it.id == "1" }.title)
    }
    @Test fun validation() { assertTrue(Validation.email("a@b.co")); assertFalse(Validation.password("short1")); assertTrue(Validation.password("longer123")) }
}
