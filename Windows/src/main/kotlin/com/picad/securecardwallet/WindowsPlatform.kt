package com.picad.securecardwallet

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.toComposeImageBitmap
import androidx.compose.ui.input.key.*
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Timer
import kotlin.concurrent.schedule

/** Copies a secret and returns what clears it again. */
fun interface SecretClipboard { fun copy(value: String): () -> Unit }

/** The Windows side of [Platform]. */
class WindowsPlatform(override val appVersion: String, private val clipboard: SecretClipboard) : Platform {
    override val keyStorage = "protected by your Windows sign-in"
    override val maxContentWidth = 640.dp
    override val sideMenu = true
    override val pinKeySize = 60.dp
    override val cardShadow = 8.dp   // a larger one is cut off beside the centred column

    private val logoPainter by lazy {
        val bytes = checkNotNull(WindowsPlatform::class.java.getResourceAsStream("/logo.png")).use { it.readBytes() }
        BitmapPainter(org.jetbrains.skia.Image.makeFromEncoded(bytes).toComposeImageBitmap())
    }
    val icon: Painter get() = logoPainter
    @Composable override fun logo(): Painter = logoPainter

    // ---- clipboard

    private val timer = Timer("clipboard", true)
    private var clear: (() -> Unit)? = null
    override fun copySecret(label: String, value: String, clearAfterMs: Long) {
        val undo = clipboard.copy(value)
        synchronized(this) { clear = undo }
        timer.schedule(clearAfterMs) { clearSecret(undo) }
    }
    private fun clearSecret(undo: () -> Unit) {
        // Another app can hold the clipboard for a moment.
        repeat(5) { if (runCatching(undo).isSuccess) { synchronized(this) { if (clear === undo) clear = null }; return }; Thread.sleep(300) }
    }
    /** The app is closing, so the timer won't get to it. */
    fun clearClipboardNow() { synchronized(this) { clear }?.let(::clearSecret) }

    // ---- keyboard

    private val backHandlers = mutableListOf<() -> Unit>()
    private var pinKeys: Pair<(Char) -> Unit, () -> Unit>? = null

    @Composable override fun BackHandler(onBack: () -> Unit) {
        val latest by rememberUpdatedState(onBack)
        DisposableEffect(Unit) { val h = { latest() }; backHandlers += h; onDispose { backHandlers -= h } }
    }
    @Composable override fun PinKeys(onDigit: (Char) -> Unit, onDelete: () -> Unit) {
        val digit by rememberUpdatedState(onDigit); val delete by rememberUpdatedState(onDelete)
        DisposableEffect(Unit) { val k = Pair({ c: Char -> digit(c) }, { delete() }); pinKeys = k; onDispose { if (pinKeys === k) pinKeys = null } }
    }
    fun onPinKey(e: KeyEvent): Boolean {
        val (digit, delete) = pinKeys ?: return false
        if (e.type != KeyEventType.KeyDown) return false
        if (e.key == Key.Backspace) { delete(); return true }
        val c = e.utf16CodePoint.toChar()
        if (c !in '0'..'9') return false
        digit(c); return true
    }
    /** Esc goes back. Dialogs handle it first. */
    fun onBackKey(e: KeyEvent): Boolean {
        if (e.key != Key.Escape || e.type != KeyEventType.KeyDown) return false
        return goBack()
    }
    /** False when there is nowhere to go back to. */
    fun goBack(): Boolean { backHandlers.lastOrNull()?.invoke() ?: return false; return true }

    override fun relativeTime(millis: Long) = relativeTime(millis, System.currentTimeMillis())

    companion object {
        fun relativeTime(millis: Long, now: Long): String {
            val min = (now - millis) / 60_000
            fun ago(n: Long, unit: String) = "$n $unit${if (n == 1L) "" else "s"} ago"
            return when {
                min < 1 -> "Just now"
                min < 60 -> ago(min, "minute")
                min < 24 * 60 -> ago(min / 60, "hour")
                min < 7 * 24 * 60 -> ago(min / (24 * 60), "day")
                else -> DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).format(Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()))
            }
        }
    }
}
