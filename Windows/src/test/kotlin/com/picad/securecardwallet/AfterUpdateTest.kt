package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Assume.assumeNotNull
import org.junit.Test
import java.io.File
import java.util.Properties

/** Opens a folder that the version people have now has filled (scripts/full-test.sh windows-update). Nothing may be lost. */
class AfterUpdateTest {
    @Test fun everythingIsStillThere() {
        val folder = System.getenv("SCW_UPDATE_FOLDER"); assumeNotNull(folder)
        fun open() = Vault(File(folder!!), Dpapi, Properties(), { 0L }) {}
        with(open()) {
            assertFalse(prefs.recoveredFromDamage); assertFalse(store.unreadable)
            assertEquals(listOf("Old Visa", "Old club", "Old note", "Old shop"), store.items.map { it.title }.sorted())
            val visa = store.items.first { it.title == "Old Visa" }
            assertEquals(listOf("4111 1111 1111 1111", "ALEX MORGAN", "09/39", "123", "4821", "Kept across updates", true), visa.run { listOf(number, holder, expiry, cvv, pin, notes, favorite) })
            assertEquals("made-up", store.items.first { it.title == "Old shop" }.secret); assertEquals("ދިވެހި 🏝️", store.items.first { it.title == "Old note" }.notes)
            assertEquals("an unsent deletion is kept", setOf("gone-item"), store.tombstones.keys)
            assertTrue(account.signedIn); assertTrue(account.recoveryReady); assertEquals("old.user@example.com", account.session!!.email); assertEquals("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", account.recoveryCode)
            assertTrue(lock.hasPin); assertFalse(lock.verify("0000")); assertTrue(lock.verify("2580"))
            assertEquals(ThemeStyle.GLASS26, theme.style); assertEquals(ThemeMode.DARK, theme.mode)
            store.upsert(VaultItem(kind = ItemKind.NOTE, title = "After the update"))
        }
        assertEquals(5, open().store.items.size)
    }
}
