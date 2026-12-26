package com.picad.securecardwallet

import org.junit.Assert.assertEquals
import org.junit.Test

class PinLimiterTest {
    private class Memory : LongStore {
        val m = mutableMapOf<String, Long>()
        override fun get(key: String) = m[key] ?: 0
        override fun put(values: Map<String, Long>) { m += values }
    }
    private val store = Memory(); private var now = 1_000_000L
    private fun limiter() = PinLimiter(store) { now }

    @Test fun schedule() {
        assertEquals(0, PinLimiter.waitAfter(4)); assertEquals(30_000, PinLimiter.waitAfter(5)); assertEquals(60_000, PinLimiter.waitAfter(6))
        assertEquals(1_920_000, PinLimiter.waitAfter(11)); assertEquals(3_600_000, PinLimiter.waitAfter(12)); assertEquals(3_600_000, PinLimiter.waitAfter(1000))
    }
    @Test fun waitsAfterFiveMissesAndSurvivesARelaunch() {
        val l = limiter(); repeat(4) { l.miss() }; assertEquals(0, l.secondsLeft())
        l.miss(); assertEquals(30, l.secondsLeft())
        now += 10_500; assertEquals(20, limiter().secondsLeft()); assertEquals(5, limiter().failed)
        now += 19_500; assertEquals(0, limiter().secondsLeft())
        l.miss(); assertEquals(60, l.secondsLeft())
    }
    @Test fun restartingThePhoneStartsTheWaitAgain() {
        val l = limiter(); repeat(6) { l.miss() }
        now = 5_000; assertEquals(60, limiter().secondsLeft())
        now += 60_000; assertEquals(0, limiter().secondsLeft())
    }
    @Test fun resetClearsEverything() {
        val l = limiter(); repeat(9) { l.miss() }; l.reset()
        assertEquals(0, l.failed); assertEquals(0, l.secondsLeft())
    }
    @Test fun message() {
        assertEquals("Too many attempts. Try again in 30 s.", PinLimiter.message(30))
        assertEquals("Too many attempts. Try again in 2 min.", PinLimiter.message(61))
    }
}
