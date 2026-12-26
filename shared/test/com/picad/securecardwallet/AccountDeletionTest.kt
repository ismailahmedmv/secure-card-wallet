package com.picad.securecardwallet

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class AccountDeletionTest {
    private val gone = AccountDeletion.Deleted("uid1", "a@example.com", "tok")

    @Test fun staleSignInAsksToConfirmAndTouchesNothing() = runBlocking {
        val log = mutableListOf<String>()
        val r = AccountDeletion.run(
            deleteAuth = { log += "auth"; throw AuthException("For your security, confirm it's you and try again.", "CREDENTIAL_TOO_OLD_LOGIN_AGAIN") },
            removeData = { log += "data" }, wipeLocal = { log += "wipe" })
        assertEquals(AccountDeletion.Outcome.NeedsReauth, r)
        assertEquals(listOf("auth"), log)
    }

    @Test fun otherFailureShowsRealErrorAndTouchesNothing() = runBlocking {
        val log = mutableListOf<String>()
        val r = AccountDeletion.run(
            deleteAuth = { throw AuthException("No connection. Check your internet and try again.") },
            removeData = { log += "data" }, wipeLocal = { log += "wipe" })
        assertEquals(AccountDeletion.Outcome.Failed("No connection. Check your internet and try again."), r)
        assertTrue(log.isEmpty())
    }

    @Test fun deletesAccountBeforeDataThenWipesDevice() = runBlocking {
        val log = mutableListOf<String>()
        val r = AccountDeletion.run(
            deleteAuth = { log += "auth"; gone },
            removeData = { d -> assertEquals("tok", d.token); log += "data" }, wipeLocal = { log += "wipe" })
        assertEquals(AccountDeletion.Outcome.Done, r)
        assertEquals(listOf("auth", "data", "wipe"), log)
    }

    @Test fun dataCleanupErrorStillFinishesOnceAccountIsGone() = runBlocking {
        var wiped = false
        val r = AccountDeletion.run(deleteAuth = { gone }, removeData = { throw SyncException("Sync failed (500).") }, wipeLocal = { wiped = true })
        assertEquals(AccountDeletion.Outcome.Done, r); assertTrue(wiped)
    }

    @Test fun reauthCodes() {
        assertTrue(AccountDeletion.needsReauth("CREDENTIAL_TOO_OLD_LOGIN_AGAIN"))
        assertTrue(AccountDeletion.needsReauth("TOKEN_EXPIRED"))
        assertFalse(AccountDeletion.needsReauth("USER_NOT_FOUND"))
        assertFalse(AccountDeletion.needsReauth(""))
    }
}
