package com.picad.securecardwallet

import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File
import java.util.Properties

/** scripts/full-test.sh copies this into the version people have now, and runs it there. AfterUpdateTest then opens the same folder with the new version. */
class FillOldVersion {
    @Test fun fill() = with(Vault(File(System.getenv("SCW_UPDATE_FOLDER")).apply { mkdirs() }, Dpapi, Properties(), { 0L }) {}) {
        store.upsert(VaultItem(kind = ItemKind.BANK_CARD, title = "Old Visa", number = "4111 1111 1111 1111", holder = "ALEX MORGAN", expiry = "09/39", cvv = "123", pin = "4821", notes = "Kept across updates", favorite = true))
        store.upsert(VaultItem(kind = ItemKind.DISCOUNT_CARD, title = "Old club", number = "GYM-1")); store.upsert(VaultItem(kind = ItemKind.PASSWORD, title = "Old shop", secret = "made-up"))
        store.upsert(VaultItem(kind = ItemKind.NOTE, title = "Old note", notes = "ދިވެހި 🏝️"))
        val gone = VaultItem(id = "gone-item", kind = ItemKind.NOTE, title = "Gone"); store.upsert(gone); store.delete(gone)
        account.saveSession(Session("uid-old", "old.user@example.com", "Email", "x", "y", System.currentTimeMillis())); account.storeRecoveryCode("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", true)
        lock.setPin("2580"); theme.set(ThemeStyle.GLASS26, ThemeMode.DARK); prefs.edit().commit(); assertEquals(4, store.items.size)
    }
}
