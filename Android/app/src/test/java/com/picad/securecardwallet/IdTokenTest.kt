package com.picad.securecardwallet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class IdTokenTest {
    private fun token(json: String) = "e30." + Base64.getUrlEncoder().withoutPadding().encodeToString(json.toByteArray()) + ".sig"

    @Test fun readsTheEmailConfirmedClaim() {
        assertTrue(IdToken.emailConfirmed(token("""{"email":"a@b.co","email_verified":true}""")))
        assertFalse(IdToken.emailConfirmed(token("""{"email":"a@b.co","email_verified":false}""")))
        assertFalse(IdToken.emailConfirmed(token("""{"email":"a@b.co"}""")))
        assertFalse(IdToken.emailConfirmed("t"))
    }
}
