package com.picad.securecardwallet

import android.content.Context
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Test
import java.io.File

/**
 * Fills the version that is live now (Android 1.1.0) with a made-up wallet, using that version's own code. It isn't
 * part of this app's tests: scripts/full-test.sh android-update copies it into a checkout of the old version, runs it,
 * installs the new version over it and runs AfterUpdateTest.
 */
class FillOldVersion {
    @Test fun fill() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val prefs = ctx.getSharedPreferences("scw", Context.MODE_PRIVATE); prefs.edit().clear().commit()
        val file = File(ctx.filesDir, "vault.sealed"); file.delete(); val sealer = AesGcm(KeystoreKey.getOrCreate())
        VaultStore(file, sealer, prefs = prefs).run {
            upsert(VaultItem(kind = ItemKind.BANK_CARD, title = "Old Visa", number = "4111 1111 1111 1111", holder = "ALEX MORGAN", expiry = "09/39", cvv = "123", pin = "4821", notes = "Kept across updates", favorite = true))
            upsert(VaultItem(kind = ItemKind.DISCOUNT_CARD, title = "Old club", number = "GYM-1")); upsert(VaultItem(kind = ItemKind.PASSWORD, title = "Old shop", secret = "made-up"))
            upsert(VaultItem(kind = ItemKind.NOTE, title = "Old note", notes = "ދިވެހި 🏝️"))
            val gone = VaultItem(id = "gone-item", kind = ItemKind.NOTE, title = "Gone"); upsert(gone); delete(gone)
        }
        AccountStore(prefs, SecurePrefs(prefs, sealer)).run {
            saveSession(Session("uid-old", "old.user@example.com", "Email", "x", "y", System.currentTimeMillis())); storeRecoveryCode("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", true) }
        LockManager(prefs).run { setPin("2580"); setBiometric(false) }
        ThemeSettings(prefs).set(ThemeStyle.GLASS26, ThemeMode.DARK); BackupManager(prefs, DriveBackupProvider(object : GoogleAuthorizer {
            override suspend fun accessToken(interactive: Boolean): String? = null; override fun signOut() {} })).setDrive(true)
        prefs.edit().commit()
    }
}
