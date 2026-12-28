package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.time.LocalDate
import javax.crypto.KeyGenerator

class LogicTest {
    private fun key() = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test fun luhn() {
        assertTrue(CardLogic.luhnValid("4111 1111 1111 1111")); assertTrue(CardLogic.luhnValid("378282246310005"))
        assertFalse(CardLogic.luhnValid("4111111111111112")); assertFalse(CardLogic.luhnValid("123")); assertFalse(CardLogic.luhnValid(""))
    }
    @Test fun brand() {
        assertEquals("VISA", CardLogic.brand("4111")); assertEquals("mastercard", CardLogic.brand("5555 5555"))
        assertEquals("mastercard", CardLogic.brand("2221000000000009")); assertEquals("AMEX", CardLogic.brand("378282246310005"))
        assertEquals("DISCOVER", CardLogic.brand("6011000990139424")); assertEquals("CARD", CardLogic.brand("9999")); assertEquals("CARD", CardLogic.brand(""))
    }
    @Test fun formatting() {
        assertEquals("4111 1111 1111 1111", CardLogic.formatted("4111111111111111"))
        assertEquals("•••• •••• •••• 1111", CardLogic.masked("4111111111111111"))
        assertEquals("•••• 1111", CardLogic.ending("4111111111111111"))
        assertEquals("12/29", CardLogic.formatExpiry("1229")); assertEquals("1", CardLogic.formatExpiry("1"))
    }
    @Test fun expiry() {
        val now = LocalDate.of(2026, 12, 1)
        assertEquals(ExpiryStatus.EXPIRED, CardLogic.expiryStatus("11/26", now)); assertEquals(ExpiryStatus.SOON, CardLogic.expiryStatus("12/26", now))
        assertEquals(ExpiryStatus.VALID, CardLogic.expiryStatus("09/29", now)); assertEquals(ExpiryStatus.UNKNOWN, CardLogic.expiryStatus("13/29", now))
        assertEquals(ExpiryStatus.UNKNOWN, CardLogic.expiryStatus("abc", now))
    }
    @Test fun generator() {
        repeat(100) {
            val p = PasswordGenerator.generate(20)
            assertEquals(20, p.length); assertTrue(p.any { it.isUpperCase() }); assertTrue(p.any { it.isDigit() }); assertTrue(p.any { it in PasswordGenerator.SYMBOLS })
        }
        assertTrue(PasswordGenerator.generate(12, false, false, false).all { it.isLowerCase() })
        assertNotEquals(PasswordGenerator.generate(), PasswordGenerator.generate())
    }
    @Test fun strength() {
        assertEquals(0, PasswordGenerator.strength("abc")); assertTrue(PasswordGenerator.strength("password") < 2)
        assertEquals(4, PasswordGenerator.strength(PasswordGenerator.generate(20)))
    }
    @Test fun cryptoRoundTripAndTamper() {
        val c = AesGcm(key()); val plain = "4111 1111 1111 1111".toByteArray()
        val sealed = c.seal(plain)
        assertFalse(String(sealed, Charsets.ISO_8859_1).contains("4111"))
        assertArrayEquals(plain, c.open(sealed))
        assertThrows(Exception::class.java) { AesGcm(key()).open(sealed) }
        val t = sealed.copyOf(); t[t.lastIndex] = (t.last().toInt() xor 0xFF).toByte()
        assertThrows(Exception::class.java) { c.open(t) }
    }
    @Test fun pinHash() {
        val s = PinHasher.newSalt()
        assertArrayEquals(PinHasher.hash("1234", s), PinHasher.hash("1234", s))
        assertFalse(PinHasher.hash("1234", s).contentEquals(PinHasher.hash("1235", s)))
        assertFalse(PinHasher.hash("1234", s).contentEquals(PinHasher.hash("1234", PinHasher.newSalt())))
    }
    @Test fun storeCrudAndEncryptedPersistence() {
        val f = File.createTempFile("vault", ".sealed").apply { delete() }
        val sealer = AesGcm(key())
        val s = VaultStore(f, sealer)
        assertTrue(s.items.isEmpty())
        var i = VaultItem(kind = ItemKind.PASSWORD, title = "Test", secret = "hunter2-secret")
        s.upsert(i); i = i.copy(title = "Renamed"); s.upsert(i)
        s.upsert(VaultItem(kind = ItemKind.PASSWORD, title = "Alpha")); s.upsert(VaultItem(kind = ItemKind.PASSWORD, title = "Zeta", favorite = true))
        assertEquals(listOf("Zeta", "Alpha", "Renamed"), s.itemsOf(ItemKind.PASSWORD).map { it.title })
        assertFalse(String(f.readBytes(), Charsets.ISO_8859_1).contains("hunter2"))
        val reloaded = VaultStore(f, sealer)
        assertEquals(3, reloaded.items.size)
        reloaded.delete(i); assertEquals(2, VaultStore(f, sealer).items.size)
        reloaded.eraseAll(); assertTrue(VaultStore(f, sealer).items.isEmpty())
        assertTrue(VaultStore(f, AesGcm(key())).items.isEmpty())
        f.delete()
    }
    @Test fun demoDataAndFields() {
        DemoData.items.filter { it.kind == ItemKind.BANK_CARD }.forEach { assertTrue(it.title, CardLogic.luhnValid(it.number)) }
        assertEquals(DemoData.items.size, VaultStore(null, null, seed = true).items.size)
        val visa = DemoData.items.first()
        assertEquals(listOf("Card name", "Card number", "Expiry date", "CVV/CVC", "Cardholder", "Account number", "PIN"), fieldsOf(visa).map { it.label })
    }
}
