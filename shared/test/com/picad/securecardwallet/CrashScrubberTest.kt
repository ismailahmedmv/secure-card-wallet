package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class CrashScrubberTest {
    private fun s(t: String) = CrashScrubber.scrub(t)!!

    @Test fun removesCardNumbersInAnyFormat() {
        for (n in listOf("4111111111111111", "4111 1111 1111 1111", "4111-1111-1111-1111", "3782 822463 10005")) {
            val out = s("Bad card $n here")
            assertFalse(out, out.contains("1111") || out.contains("822463"))
            assertEquals("Bad card [number] here", out)
        }
    }
    @Test fun removesPinsCvvAndCodes() {
        assertEquals("PIN [number] wrong, CVV [number]", s("PIN 482913 wrong, CVV 123"))
    }
    @Test fun removesEmailsUrlsAndTokens() {
        assertEquals("user [email] failed", s("user jane.doe@example.com failed"))
        assertEquals("GET [url]", s("GET https://firestore.googleapis.com/v1/projects/x/docs?key=AIzaSyAbc"))
        assertEquals("token [redacted] bad", s("token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abc bad"))
        assertEquals("key [redacted]", s("key 3q2+7wABAgMEBQYHCAkKCwwNDg8Q"))
    }
    @Test fun keepsUsefulCrashText() {
        assertEquals("Index 5 out of bounds for length 2", s("Index 5 out of bounds for length 2"))
        assertEquals("lateinit property store has not been initialized", s("lateinit property store has not been initialized"))
    }
    @Test fun capsLengthAndHandlesNull() {
        assertNull(CrashScrubber.scrub(null))
        assertEquals(501, s("a ".repeat(400)).length)
    }
}
