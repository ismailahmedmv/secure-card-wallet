package com.picad.securecardwallet

import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/** A device that joined a synced wallet and doesn't have its items yet. */
class FirstSyncTest {
    private class FakeDrive : BackupProvider {
        override val name = "Drive"; var saved: ByteArray? = null
        override suspend fun upload(uid: String, data: ByteArray) { saved = data }
        override suspend fun download(uid: String) = saved
        override suspend fun delete(uid: String) { saved = null }
    }
    private val prefs = Memory(); private val drive = FakeDrive(); private val code = RecoveryCode.generate()
    private val account = AccountStore(prefs, SecurePrefs(prefs, null)).also { signIn(it, "me") }
    private val sync = SyncManager(prefs, offForTests = true); private val backup = BackupManager(prefs, drive).also { it.setDrive(true) }
    private val store = VaultStore(null, null)
    private fun signIn(a: AccountStore, uid: String) = a.saveSession(Session(uid, "$uid@example.com", "Email", "x", "y", System.currentTimeMillis()))
    @After fun tearDown() = RemoteSwitches.init(Memory())

    @Test fun automaticBackupWaitsButBackUpNowDoesNot() = runBlocking {
        sync.join(code.lowercase(), account)
        assertEquals(code, account.recoveryCode); assertTrue(account.recoveryReady)
        assertFalse(backup.autoBackup(store, account, sync)); assertNull(drive.saved)
        assertTrue(backup.backupNow(store, account)); assertNotNull(drive.saved)
    }
    @Test fun aNewWalletBacksUpAtOnce() = runBlocking {
        account.storeRecoveryCode(code, true)
        assertTrue(backup.autoBackup(store, account, sync)); assertNotNull(drive.saved)
    }
    @Test fun isRememberedForThatAccountOnly() {
        sync.join(code, account)
        val restarted = SyncManager(prefs); assertTrue(restarted.awaitsFirstSync(account))
        signIn(account, "someone else"); assertFalse(restarted.awaitsFirstSync(account))
        account.signOut(); assertFalse(restarted.awaitsFirstSync(account))
    }
    @Test fun theNoteShowsOnlyWhileSyncIsSwitchedOff() {
        val switches = Memory(); RemoteSwitches.init(switches)
        RemoteSwitches.apply("""{"sync": false}"""); assertNull(sync.pausedNote(account))
        sync.join(code, account); assertEquals("Sync is paused for maintenance. Your items will appear when it's back.", sync.pausedNote(account))
        RemoteSwitches.apply("""{"sync": true}"""); assertNull(sync.pausedNote(account))
    }
}
