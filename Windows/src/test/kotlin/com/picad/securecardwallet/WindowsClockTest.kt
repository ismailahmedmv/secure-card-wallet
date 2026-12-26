package com.picad.securecardwallet

import org.junit.Assert.assertEquals
import org.junit.Test

class WindowsClockTest {
    private val wrap = 1L shl 32

    @Test fun simple() = assertEquals(4_000, WindowsClock.idleBetween(10_000, 6_000))
    @Test fun lastInputAboveSignedRange() = assertEquals(500, WindowsClock.idleBetween(3_000_000_500, 3_000_000_000L.toInt()))
    @Test fun acrossTheWrap() = assertEquals(1_500, WindowsClock.idleBetween(wrap + 500, (wrap - 1_000).toInt()))
    @Test fun afterManyWraps() = assertEquals(700, WindowsClock.idleBetween(5 * wrap + 1_700, 1_000))
    @Test fun inputJustAfterTheClockWasRead() = assertEquals(0, WindowsClock.idleBetween(10_000, 10_016))
    @Test fun longIdleIsKept() = assertEquals(30L * 86_400_000, WindowsClock.idleBetween(30L * 86_400_000 + 5, 5))
}
