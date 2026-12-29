package com.picad.securecardwallet

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.WindowPosition
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import kotlinx.coroutines.delay
import java.awt.Desktop
import java.awt.Dimension
import java.awt.Frame
import java.awt.GraphicsEnvironment
import java.io.File
import java.io.RandomAccessFile
import java.net.URI
import java.nio.channels.FileLock
import java.util.Properties
import javax.swing.JOptionPane
import kotlin.system.exitProcess

/** Everything the screens work with. Built once at start. */
class Vault(dir: File, protector: KeyProtector, config: Properties, uptime: () -> Long, openBrowser: (String) -> Unit) {
    val prefs = SealedPrefs.open(dir, protector)
    private val sealer = AesGcm(prefs.vaultKey)
    private val secure = SecurePrefs(prefs, sealer)
    val store = VaultStore(File(dir, SealedPrefs.VAULT), sealer, prefs = prefs)
    val lock = LockManager(prefs, uptime)
    val account = AccountStore(prefs, secure)
    val google = DesktopGoogle(config.getProperty("google.clientId", ""), config.getProperty("google.clientSecret", ""), secure, openBrowser)
    val backup = BackupManager(prefs, DriveBackupProvider(google))
    val sync = SyncManager(prefs)
    val shares = ShareCenter()
    val theme = ThemeSettings(prefs)
}

@Composable
fun WalletWindow(vault: Vault, platform: WindowsPlatform) {
    CompositionLocalProvider(LocalPlatform provides platform) {
        with(vault) { VaultApp(store, lock, account, backup, google, sync, shares, theme, onBiometric = {}) }
        var notice by remember { mutableStateOf(vault.prefs.recoveredFromDamage) }
        if (notice) AlertDialog(onDismissRequest = { notice = false }, title = { Text("Your saved data couldn't be opened") },
            text = { Text("Windows couldn't unlock the vault on this PC, so the app is starting fresh. Sign in and enter your recovery code to get your synced items back. The old files were kept.") },
            confirmButton = { TextButton(onClick = { notice = false }) { Text("OK") } })
    }
}

fun main() {
    if (!System.getProperty("os.name").startsWith("Windows")) { System.err.println("Secure Card Wallet for Windows only runs on Windows."); exitProcess(1) }
    val dir = File(System.getenv("LOCALAPPDATA") ?: "${System.getProperty("user.home")}\\AppData\\Local", "Secure Card Wallet")
    dir.mkdirs()
    // Two copies would overwrite each other's changes.
    onlyCopy = lockFolder(dir)
    if (onlyCopy == null) fail("Secure Card Wallet is already open.", JOptionPane.INFORMATION_MESSAGE)
    val config = Properties().apply { Vault::class.java.getResourceAsStream("/app.properties")?.use { load(it) } }
    val vault = try { Vault(dir, Dpapi, config, WindowsClock::uptime) { Desktop.getDesktop().browse(URI(it)) } }
        catch (e: Exception) { fail("Your vault files can't be read right now. Nothing was changed. Close other programs or restart your PC, then try again.") }
    RemoteSwitches.init(vault.prefs)
    Thread { RemoteSwitches.refresh() }.apply { isDaemon = true }.start()
    val platform = WindowsPlatform(config.getProperty("version", "")) { value ->
        val copied = WindowsClipboard.copySecret(value); { WindowsClipboard.clearIfUnchanged(copied) }
    }

    runApp(vault, platform, object : Desk {
        override fun uptime() = WindowsClock.uptime()
        override fun idleMillis() = WindowsClock.idleMillis()
        override fun protect(window: Long) { WindowsScreen.blockCapture(window) }
    })
}

/** What the window needs from Windows itself. Tests pass a stand-in. */
interface Desk { fun uptime(): Long; fun idleMillis(): Long; fun protect(window: Long) }

fun runApp(vault: Vault, platform: WindowsPlatform, desk: Desk) = application {
    val screen = remember { GraphicsEnvironment.getLocalGraphicsEnvironment().maximumWindowBounds }
    val state = rememberWindowState(position = WindowPosition.PlatformDefault, size = DpSize(minOf(1100, screen.width).dp, minOf(800, screen.height).dp))
    Window(onCloseRequest = { platform.clearClipboardNow(); exitApplication() }, state = state, title = "Secure Card Wallet", icon = platform.icon,
        onPreviewKeyEvent = platform::onPinKey, onKeyEvent = platform::onBackKey) {
        LaunchedEffect(Unit) { window.minimumSize = Dimension(420, 600); desk.protect(window.windowHandle) }
        LaunchedEffect(Unit) {
            val auto = AutoLock(); var last = desk.uptime()
            while (true) {
                delay(1000)
                val now = desk.uptime()
                val slept = now - last > 30_000; last = now   // a long gap means the PC was asleep
                val away = !window.isActive && !vault.google.waitingForBrowser
                if (auto.shouldLock(window.extendedState and Frame.ICONIFIED != 0, !away, desk.idleMillis(), now) || slept) vault.lock.lock()
            }
        }
        WalletWindow(vault, platform)
    }
}

/** Kept here because a lock that is garbage collected is released. */
private var onlyCopy: FileLock? = null
/** Null when another copy has it. */
private fun lockFolder(dir: File): FileLock? = runCatching { RandomAccessFile(File(dir, "app.lock"), "rw").channel.tryLock() }.getOrNull()

private fun fail(message: String, kind: Int = JOptionPane.ERROR_MESSAGE): Nothing {
    JOptionPane.showMessageDialog(null, message, "Secure Card Wallet", kind)
    exitProcess(1)
}
