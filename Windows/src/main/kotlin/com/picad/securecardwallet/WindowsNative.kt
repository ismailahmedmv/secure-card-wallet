package com.picad.securecardwallet

import com.sun.jna.Native
import com.sun.jna.Pointer
import com.sun.jna.WString
import com.sun.jna.platform.win32.BaseTSD.SIZE_T
import com.sun.jna.platform.win32.Crypt32Util
import com.sun.jna.platform.win32.User32
import com.sun.jna.platform.win32.WinCrypt
import com.sun.jna.platform.win32.WinDef.HWND
import com.sun.jna.platform.win32.WinUser
import com.sun.jna.win32.StdCallLibrary
import com.sun.jna.win32.W32APIOptions

/** Encrypts data so that only this Windows user can read it back. */
interface KeyProtector { fun protect(plain: ByteArray): ByteArray; fun unprotect(data: ByteArray): ByteArray }

/** Windows' own data protection, tied to the signed-in user. */
object Dpapi : KeyProtector {
    // Not a secret. Changing it makes every existing settings file unreadable.
    private val entropy = "com.picad.securecardwallet/settings/v1".encodeToByteArray()
    override fun protect(plain: ByteArray): ByteArray =
        Crypt32Util.cryptProtectData(plain, entropy, WinCrypt.CRYPTPROTECT_UI_FORBIDDEN, "", null)
    override fun unprotect(data: ByteArray): ByteArray =
        Crypt32Util.cryptUnprotectData(data, entropy, WinCrypt.CRYPTPROTECT_UI_FORBIDDEN, null)
}

/** The calls jna-platform doesn't have. Handles are Pointers, so they are 64 bits wide. */
@Suppress("FunctionName")
internal interface UserCalls : StdCallLibrary {
    fun OpenClipboard(owner: HWND?): Boolean
    fun CloseClipboard(): Boolean
    fun EmptyClipboard(): Boolean
    fun SetClipboardData(format: Int, memory: Pointer): Pointer?
    fun RegisterClipboardFormatW(name: WString): Int
    fun GetClipboardSequenceNumber(): Int
    fun SetWindowDisplayAffinity(window: HWND, affinity: Int): Boolean
}

@Suppress("FunctionName")
internal interface KernelCalls : StdCallLibrary {
    fun GlobalAlloc(flags: Int, bytes: SIZE_T): Pointer?
    fun GlobalLock(memory: Pointer): Pointer?
    fun GlobalUnlock(memory: Pointer): Boolean
    fun GlobalFree(memory: Pointer): Pointer?
    fun GetTickCount64(): Long
}

/** Loaded on first use, so the rest of this file also works off Windows (in tests). */
private object Win {
    val user: UserCalls by lazy { Native.load("user32", UserCalls::class.java, W32APIOptions.UNICODE_OPTIONS) }
    val kernel: KernelCalls by lazy { Native.load("kernel32", KernelCalls::class.java, W32APIOptions.UNICODE_OPTIONS) }
}

object WindowsClipboard {
    private const val CF_UNICODETEXT = 13
    private const val GMEM_MOVEABLE = 2
    // Any data in the first format keeps clipboard monitors away; a 0 in the other two means "no".
    private val keepPrivate = listOf("ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard")

    /** Copies [value], kept out of Win+V history and the cloud clipboard. Returns a number for [clearIfUnchanged]. */
    fun copySecret(value: String): Int {
        withClipboard {
            check(Win.user.EmptyClipboard()) { "Couldn't clear the clipboard (error ${Native.getLastError()})." }
            keepPrivate.forEach { put(Win.user.RegisterClipboardFormatW(WString(it)), ByteArray(4)) }
            put(CF_UNICODETEXT, value.toByteArray(Charsets.UTF_16LE) + ByteArray(2))
        }
        // Read after closing: closing may itself move the number on, and then the secret would never be cleared.
        return Win.user.GetClipboardSequenceNumber()
    }

    /** Empties the clipboard unless something else was copied since. */
    fun clearIfUnchanged(sequence: Int) {
        if (Win.user.GetClipboardSequenceNumber() != sequence) return
        // Checked again once open, when nobody else can change it.
        withClipboard { if (Win.user.GetClipboardSequenceNumber() == sequence) Win.user.EmptyClipboard() }
    }

    private fun put(format: Int, bytes: ByteArray) {
        check(format != 0) { "Couldn't register a clipboard format." }
        val memory = checkNotNull(Win.kernel.GlobalAlloc(GMEM_MOVEABLE, SIZE_T(bytes.size.toLong()))) { "Not enough memory to copy." }
        var handedOver = false
        try {
            val p = checkNotNull(Win.kernel.GlobalLock(memory)) { "Not enough memory to copy." }
            try { p.write(0, bytes, 0, bytes.size) } finally { Win.kernel.GlobalUnlock(memory) }
            handedOver = Win.user.SetClipboardData(format, memory) != null
            check(handedOver) { "Couldn't write to the clipboard (error ${Native.getLastError()})." }
        } finally { if (!handedOver) Win.kernel.GlobalFree(memory) }   // on success Windows owns it
    }

    private fun withClipboard(work: () -> Unit) {
        // Windows documents that writing can fail when no window owns the clipboard, so use a hidden one for the moment.
        val owner: HWND? = User32.INSTANCE.CreateWindowEx(0, "STATIC", "", 0, 0, 0, 0, 0, HWND(Pointer(-3L)), null, null, null)   // -3 = HWND_MESSAGE
        try {
            open(owner)
            try { work() } finally { Win.user.CloseClipboard() }
        } finally { if (owner != null) User32.INSTANCE.DestroyWindow(owner) }
    }

    private fun open(owner: HWND?) {
        repeat(8) { if (Win.user.OpenClipboard(owner)) return; Thread.sleep(25) }
        throw IllegalStateException("The clipboard is in use by another app. Try again.")
    }
}

object WindowsScreen {
    private const val WDA_MONITOR = 0x1
    private const val WDA_EXCLUDEFROMCAPTURE = 0x11
    /** Hides the window from screenshots and screen sharing. Before Windows 10 2004 it shows up as a black box instead. */
    fun blockCapture(hwnd: Long): Boolean {
        if (hwnd == 0L) return false
        val window = HWND(Pointer(hwnd))
        return Win.user.SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) || Win.user.SetWindowDisplayAffinity(window, WDA_MONITOR)
    }
}

object WindowsClock {
    /** Milliseconds since Windows started, including sleep. */
    fun uptime(): Long = Win.kernel.GetTickCount64()

    /** Milliseconds since the last key press or mouse move in any app. */
    fun idleMillis(): Long {
        val info = WinUser.LASTINPUTINFO()
        if (!User32.INSTANCE.GetLastInputInfo(info)) return 0
        return idleBetween(uptime(), info.dwTime)
    }

    /** [lastInput] is only the low 32 bits of the uptime and starts over every 49.7 days. */
    internal fun idleBetween(uptime: Long, lastInput: Int): Long {
        val idle = (uptime - lastInput) and 0xFFFFFFFFL
        // An input stamped slightly after `uptime` was read would look like 49 days without input.
        return if (idle > 0xFFFFFFFFL - 60_000) 0 else idle
    }
}
