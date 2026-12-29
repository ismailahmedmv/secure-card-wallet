package com.picad.securecardwallet

import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.time.LocalDate

/** The key-value settings store. Same shape as Android's SharedPreferences, so both platforms share the code that uses it. */
interface Prefs {
    fun getString(key: String, default: String?): String?
    fun getBoolean(key: String, default: Boolean): Boolean
    fun getLong(key: String, default: Long): Long
    fun edit(): Editor

    interface Editor {
        fun putString(key: String, value: String?): Editor
        fun putBoolean(key: String, value: Boolean): Editor
        fun putLong(key: String, value: Long): Editor
        fun remove(key: String): Editor
        /** Saves, possibly in the background. */
        fun apply()
        /** Saves before returning; false if it failed. */
        fun commit(): Boolean
    }
}

/** An app icon the person can choose. */
class IconChoice(val id: String, val name: String, val preview: @Composable () -> Painter)

/** What the shared screens need from the device they run on. */
interface Platform {
    val hasBiometrics: Boolean get() = false
    /** A fingerprint or face is set up, so asking for it works right now. */
    val biometricsReady: Boolean get() = hasBiometrics
    val canShareText: Boolean get() = false
    val maxContentWidth: Dp get() = Dp.Unspecified
    /** A menu at the side and cards in rows once the window is wide enough. */
    val sideMenu: Boolean get() = false
    val pinKeySize: Dp get() = 76.dp
    val cardShadow: Dp get() = 16.dp
    /** Completes "encrypted using a key …" in Settings. */
    val keyStorage: String
    val appVersion: String
    /** Empty when the icon can't be changed. */
    val icons: List<IconChoice> get() = emptyList()

    /** The device can show a reminder on a later day while the app is closed. */
    val canRemind: Boolean get() = false
    /** Replaces all earlier reminders. */
    fun remindOn(days: List<LocalDate>) {}
    /** What to call to ask for permission to show them. */
    @Composable fun reminderPermission(onAnswer: (Boolean) -> Unit): () -> Unit = { onAnswer(false) }

    val canReportCrashes: Boolean get() = false
    fun crashReportsOn(): Boolean = false
    fun setCrashReports(on: Boolean) {}
    fun currentIcon(): String = ""
    fun setIcon(id: String) {}
    fun relativeTime(millis: Long): String
    /** Copies a secret, keeps it out of clipboard history where possible, and clears it after [clearAfterMs]. */
    fun copySecret(label: String, value: String, clearAfterMs: Long)
    fun shareText(title: String, text: String) {}

    @Composable fun logo(): Painter
    @Composable fun BackHandler(onBack: () -> Unit)
    /** Camera, photo and NFC card entry in the editor. Shows nothing where that isn't supported. */
    @Composable fun ScanControls(item: VaultItem, onChange: (VaultItem) -> Unit) {}
    /** Lets a physical keyboard type the PIN. */
    @Composable fun PinKeys(onDigit: (Char) -> Unit, onDelete: () -> Unit) {}
    /** True when [KeepBright] does something. */
    val canKeepBright: Boolean get() = false
    /** Full brightness while this is on the screen, because a scanner can't read a dim one. */
    @Composable fun KeepBright() {}
    @Composable fun WindowChrome(palette: Palette) {}
}

val LocalPlatform = staticCompositionLocalOf<Platform> { error("No Platform provided") }
