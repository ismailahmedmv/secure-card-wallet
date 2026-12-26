package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.awt.Toolkit
import java.awt.datatransfer.DataFlavor
import java.awt.datatransfer.StringSelection

/** The real Windows calls. Skipped on other systems. */
class WindowsNativeTest {
    @Before fun onlyOnWindows() = assumeTrue(System.getProperty("os.name").startsWith("Windows"))

    @Test fun protectedDataReadsBackUnlessChanged() {
        val plain = "vault key".encodeToByteArray(); val data = Dpapi.protect(plain)
        assertFalse(data.decodeToString().contains("vault key"))
        assertArrayEquals(plain, Dpapi.unprotect(data))
        data[data.size / 2] = (data[data.size / 2] + 1).toByte()
        assertThrows(Exception::class.java) { Dpapi.unprotect(data) }
    }

    private val clipboard get() = Toolkit.getDefaultToolkit().systemClipboard
    private fun text() = if (clipboard.isDataFlavorAvailable(DataFlavor.stringFlavor)) clipboard.getData(DataFlavor.stringFlavor) as String else null

    @Test fun copiedSecretIsCleared() {
        val copied = WindowsClipboard.copySecret("4111 – é")
        assertEquals("4111 – é", text())
        WindowsClipboard.clearIfUnchanged(copied)
        assertNull(text())
    }
    @Test fun somethingNewerIsLeftAlone() {
        val copied = WindowsClipboard.copySecret("old")
        clipboard.setContents(StringSelection("new"), null)
        WindowsClipboard.clearIfUnchanged(copied)
        assertEquals("new", text())
    }

    @Test fun clocks() {
        val uptime = WindowsClock.uptime()
        assertTrue("$uptime", uptime > 0)
        assertTrue(WindowsClock.idleMillis() in 0..WindowsClock.uptime())
    }
}
