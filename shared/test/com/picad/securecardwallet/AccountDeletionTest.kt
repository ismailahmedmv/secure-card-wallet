package com.picad.securecardwallet

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class AccountDeletionTest {
    private val access = AccountDeletion.Access("uid1", "a@example.com", "tok")
    private val log = mutableListOf<String>()
    private fun run(prepare: () -> Unit = {}, data: () -> Unit = {}, auth: () -> Unit = {}) = runBlocking {
        AccountDeletion.run(prepare = { log += "prepare"; prepare(); access }, removeData = { assertEquals(access, it); log += "data"; data() },
            deleteAuth = { assertEquals(access, it); log += "auth"; auth() }, wipeLocal = { log += "wipe" })
    }

    @Test fun deletesDataBeforeTheAccountThenWipesDevice() {
        assertEquals(AccountDeletion.Outcome.Done, run())
        assertEquals(listOf("prepare", "data", "auth", "wipe"), log)
    }

    @Test fun staleSignInAsksToConfirmAndTouchesNothing() {
        assertEquals(AccountDeletion.Outcome.NeedsReauth, run(prepare = { throw AuthException("For your security, confirm it's you and try again.", "CREDENTIAL_TOO_OLD_LOGIN_AGAIN") }))
        assertEquals(listOf("prepare"), log)
    }

    @Test fun otherFailureShowsRealErrorAndTouchesNothing() {
        assertEquals(AccountDeletion.Outcome.Failed("This account has been disabled."), run(prepare = { throw AuthException("This account has been disabled.", "USER_DISABLED") }))
        assertEquals(listOf("prepare"), log)
    }

    @Test fun keepsTheAccountWhenItsDataCouldNotBeDeleted() {
        val r = run(data = { throw SyncException("Sync failed (500).") })
        assertEquals("Couldn't delete all your data, so your account is still here. Try again.", (r as AccountDeletion.Outcome.Failed).message)
        assertEquals(listOf("prepare", "data"), log)
    }

    @Test fun losingTheConnectionKeepsTheAccountAndThisDevice() {
        assertEquals(AccountDeletion.Outcome.Failed("No connection. Check your internet and try again."), run(data = { throw java.net.UnknownHostException("firestore.googleapis.com") }))
        assertFalse("wipe" in log)
    }

    @Test fun keepsThisDeviceWhenTheAccountCouldNotBeDeleted() {
        assertEquals(AccountDeletion.Outcome.NeedsReauth, run(auth = { throw AuthException("Confirm it's you.", "CREDENTIAL_TOO_OLD_LOGIN_AGAIN") }))
        assertFalse("wipe" in log)
    }

    private fun token(json: String) = "e30." + Base64.getUrlEncoder().withoutPadding().encodeToString(json.toByteArray()) + ".sig"
    @Test fun recentSignInUsesTheServersTimes() {
        assertTrue(AccountDeletion.recentSignIn(token("""{"auth_time":1000,"iat":1239}""")))
        assertFalse(AccountDeletion.recentSignIn(token("""{"auth_time":1000,"iat":1240}""")))
        assertFalse(AccountDeletion.recentSignIn(token("""{"iat":1240}""")))
        assertFalse(AccountDeletion.recentSignIn("t"))
    }

    @Test fun reauthCodes() {
        assertTrue(AccountDeletion.needsReauth("CREDENTIAL_TOO_OLD_LOGIN_AGAIN"))
        assertTrue(AccountDeletion.needsReauth("TOKEN_EXPIRED"))
        assertFalse(AccountDeletion.needsReauth("USER_NOT_FOUND"))
        assertFalse(AccountDeletion.needsReauth(""))
    }
}
