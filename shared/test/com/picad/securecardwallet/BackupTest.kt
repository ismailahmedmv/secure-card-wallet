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
    /** Built the way iOS/SecureCardWallet/Backup.swift writes it (JSONEncoder, dates as milliseconds with fractions). */
    @Test fun readsAnIphoneBackup() {
        val code = RecoveryCode.generate(); val salt = ByteArray(16) { 7 }; val nonce = ByteArray(12) { 9 }
        val plain = """{"createdAt":1766750000123.4561,"device":"iPhone","items":[{"colorIndex":2,"cvv":"","expiry":"09\/29","favorite":true,"holder":"ALEX","id":"A1B2C3D4-0000-4000-8000-00000000000F","kind":"bankCard","login":"","notes":"","number":"4111","pin":"","secret":"","title":"Visa","updated":1766740000999.75,"website":""},{"id":"b","kind":"note"}],"version":1}"""
        val key = javax.crypto.spec.SecretKeySpec(BackupCrypto.hkdf(RecoveryCode.normalize(code).toByteArray(), salt, "securecardwallet-backup-v1".toByteArray()), "AES")
        val c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding"); c.init(1, key, javax.crypto.spec.GCMParameterSpec(128, nonce))
        val b64 = java.util.Base64.getEncoder(); val box = b64.encodeToString(nonce + c.doFinal(plain.toByteArray()))
        val file = """{"box":"$box","createdAt":1766750000123.4561,"format":"securecardwallet-backup","itemCount":1,"salt":"${b64.encodeToString(salt)}","uid":"u1","version":1}"""
        val p = BackupCrypto.open(file.toByteArray(), code)
        assertEquals(VaultItem("a1b2c3d4-0000-4000-8000-00000000000f", ItemKind.BANK_CARD, "Visa", "4111", "ALEX", "09/29", colorIndex = 2, favorite = true, updated = 1766740000999), p.items[0])
        assertEquals(VaultItem("b", ItemKind.NOTE, updated = 0), p.items[1])
        assertEquals(1766750000123, p.createdAt); assertEquals("iPhone", p.device)
    }
    @Test fun mergeNewestWins() {
        val s = VaultStore(null, null)
        val a = VaultItem(id = "1", kind = ItemKind.NOTE, title = "old", updated = 1)
        s.merge(listOf(a)); val (added, updated) = s.merge(listOf(a.copy(title = "new", updated = 2), VaultItem(id = "2", kind = ItemKind.NOTE)))
        assertEquals(1, added); assertEquals(1, updated); assertEquals("new", s.items.first { it.id == "1" }.title)
    }
    @Test fun validation() { assertTrue(Validation.email("a@b.co")); assertFalse(Validation.password("short1")); assertTrue(Validation.password("longer123")) }
}
