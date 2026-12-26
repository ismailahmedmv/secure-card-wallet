package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class AutoLockTest {
    private val lock = AutoLock(idleLimitMs = 300, awayLimitMs = 100)
    private fun check(now: Long, focused: Boolean = true, minimized: Boolean = false, idle: Long = 0) = lock.shouldLock(minimized, focused, idle, now)

    @Test fun staysOpenWhileInUse() { assertFalse(check(0)); assertFalse(check(1_000_000)) }
    @Test fun locksAtOnceWhenMinimized() = assertTrue(check(0, minimized = true))
    @Test fun locksAfterNoInput() { assertFalse(check(0, idle = 299)); assertTrue(check(1, idle = 300)) }
    @Test fun locksAfterTimeAway() {
        assertFalse(check(1000, focused = false)); assertFalse(check(1099, focused = false)); assertTrue(check(1100, focused = false))
    }
    @Test fun comingBackStartsTheAwayTimeAgain() {
        check(1000, focused = false); assertFalse(check(1090))
        assertFalse(check(1100, focused = false)); assertFalse(check(1199, focused = false)); assertTrue(check(1200, focused = false))
    }
    @Test fun usualLimits() { assertEquals(300_000, AutoLock().idleLimitMs); assertEquals(120_000, AutoLock().awayLimitMs) }
}
