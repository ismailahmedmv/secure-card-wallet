package com.picad.securecardwallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GoogleAuthErrorsTest {
    @Test fun cancelCodesAreCancellations() {
        assertTrue(GoogleAuthErrors.isCancel(16))
        assertTrue(GoogleAuthErrors.isCancel(12501))
        assertFalse(GoogleAuthErrors.isCancel(10))
        assertEquals(GoogleAuthErrors.CANCELLED_MESSAGE, GoogleAuthErrors.message(16))
    }

    @Test fun developerErrorIsNotReportedAsCancelled() {
        val m = GoogleAuthErrors.message(10)
        assertTrue(m.contains("code 10"))
        assertFalse(m.contains("cancelled"))
    }

    @Test fun networkProblemsSayCheckInternet() {
        listOf(7, 14, 15).forEach { assertTrue(GoogleAuthErrors.message(it).contains("internet")) }
    }

    @Test fun unknownCodesKeepTheCode() {
        assertEquals("Google sign-in failed (code 99).", GoogleAuthErrors.message(99))
        assertTrue(GoogleAuthErrors.message(12500).contains("code 12500"))
        assertTrue(GoogleAuthErrors.message(null).isNotBlank())
    }

    @Test fun firebaseIdpErrorsAreFriendly() {
        assertTrue(FirebaseAuthRest.friendly("INVALID_IDP_RESPONSE : bad token").startsWith("Google didn't accept"))
        assertTrue(FirebaseAuthRest.friendly("OPERATION_NOT_ALLOWED").contains("turned off"))
        assertTrue(FirebaseAuthRest.friendly("INVALID_ID_TOKEN").contains("Sign in again"))
        assertEquals("Something went wrong (WHATEVER).", FirebaseAuthRest.friendly("WHATEVER"))
        assertTrue(FirebaseAuthRest.friendly("NEED_CONFIRMATION").contains("another sign-in method"))
    }
}
