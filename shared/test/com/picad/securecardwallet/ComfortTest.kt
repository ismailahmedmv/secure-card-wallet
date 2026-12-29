package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class ComfortTest {
    private fun card(expiry: String) = VaultItem(kind = ItemKind.BANK_CARD, title = "x", expiry = expiry)

    @Test fun remindsInTheLastMonth() {
        val today = LocalDate.of(2026, 12, 27)
        assertEquals(listOf(LocalDate.of(2027, 1, 1), LocalDate.of(2029, 9, 1)),
            ExpiryReminders.dates(listOf(card("09/29"), card("01/27"), card("1/2027"), card("12/26"), card("01/20"), card(""), card("13/30"), card("ab/cd"), card("01/-5"), VaultItem(kind = ItemKind.NOTE, expiry = "05/30")), today))
        assertEquals("on the day itself too, so opening the app that morning doesn't cancel it", listOf(LocalDate.of(2027, 1, 1)), ExpiryReminders.dates(listOf(card("01/27")), LocalDate.of(2027, 1, 1)))
        assertEquals(1, ExpiryReminders.lastMonth(listOf(card("12/26"), card("01/27"), card("11/26")), today).size)
    }
    @Test fun aNoticeNamesNoCard() { assertFalse(Regex("[0-9•]").containsMatchIn(ExpiryReminders.TITLE + ExpiryReminders.TEXT)) }

    @Test fun onlyWebPagesOpen() {
        assertEquals("https://github.com", webAddress(" github.com ")); assertEquals("http://shop.example.com/a?b=1", webAddress("http://shop.example.com/a?b=1"))
        for (bad in listOf("", "github", "javascript:alert(1)", "file:///etc/passwd", "intent://x.example#Intent;end", "https://bank.example@evil.example", "not a site.com", "ms-settings://a.b", "https://")) assertNull(bad, webAddress(bad))
    }

    @Test fun fourAndSixDigitPins() {
        val values = mutableMapOf<String, Any>(); val prefs = prefsIn(values)
        val lock = LockManager(prefs) { 0 }
        lock.setPin("2580"); values.remove("pin.length")   // how an older version left it
        assertEquals(4, lock.pinLength); assertTrue("an older PIN still opens the app", LockManager(prefs) { 0 }.verify("2580"))
        lock.setPin("258025"); assertEquals(6, LockManager(prefs) { 0 }.pinLength); assertTrue(lock.verify("258025")); assertFalse(lock.verify("2580"))
        lock.resetPin(); assertEquals(4, lock.pinLength); assertFalse(lock.hasPin)
    }

    @Test fun aQuickReturnNeedsNoScan() {
        var now = 1_000_000L; val limit = 5 * 60_000L
        val lock = LockManager(prefsIn(mutableMapOf())) { now }
        assertFalse("nothing to come back from", lock.comeBack())
        lock.unlocked = true
        lock.leave(); now += limit - 1; assertFalse(lock.comeBack()); assertTrue(lock.unlocked)
        now += limit; assertFalse("time inside the app doesn't count", lock.comeBack()); assertTrue(lock.unlocked)
        lock.leave(); now += limit - 1; lock.comeBack(); lock.leave(); now += limit - 1; assertFalse("each visit elsewhere counts by itself", lock.comeBack())
        assertEquals("what was revealed is hidden each time", 3, lock.timesLeft)
        lock.changingPin = true
        lock.leave(); now += limit; assertTrue(lock.comeBack()); assertFalse(lock.unlocked); assertFalse(lock.changingPin)
        lock.unlocked = true; lock.lock(); lock.leave(); now += 1; lock.comeBack(); assertFalse("\"Lock now\" stays locked", lock.unlocked)
        assertFalse("a fresh start is locked", LockManager(prefsIn(mutableMapOf())) { now }.unlocked)
    }

    private fun prefsIn(values: MutableMap<String, Any>) = object : Prefs {
        override fun getString(key: String, default: String?) = values[key] as? String ?: default
        override fun getBoolean(key: String, default: Boolean) = values[key] as? Boolean ?: default
        override fun getLong(key: String, default: Long) = values[key] as? Long ?: default
        override fun edit() = object : Prefs.Editor {
            override fun putString(key: String, value: String?) = apply { if (value == null) values.remove(key) else values[key] = value }
            override fun putBoolean(key: String, value: Boolean) = apply { values[key] = value }
            override fun putLong(key: String, value: Long) = apply { values[key] = value }
            override fun remove(key: String) = apply { values.remove(key) }
            override fun apply() {}
            override fun commit() = true
        }
    }
}
