package com.picad.securecardwallet

import androidx.compose.ui.unit.em
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val Dim: Color @Composable @ReadOnlyComposable get() = LocalContentColor.current.copy(alpha = 0.65f)

/** Enter on a physical keyboard submits the form. Goes on the fields, before they use the key up themselves. */
private fun Modifier.onEnter(action: () -> Unit) = onPreviewKeyEvent {
    (it.key == Key.Enter || it.key == Key.NumPadEnter) && it.type == KeyEventType.KeyDown && run { action(); true }
}

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, light: Boolean = false, icon: androidx.compose.ui.graphics.vector.ImageVector? = null, onClick: () -> Unit) {
    Button(onClick = onClick, enabled = enabled, modifier = modifier.fillMaxWidth().heightIn(min = 52.dp), shape = RoundedCornerShape(26.dp), contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
        colors = if (light) (if (LocalPalette.current.dark) ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black) else ButtonDefaults.buttonColors(containerColor = LocalPalette.current.accent, contentColor = Color.White))
            else ButtonDefaults.buttonColors(containerColor = LocalContentColor.current.copy(alpha = 0.1f), contentColor = LocalContentColor.current)) {
        if (icon != null) { Icon(icon, null, Modifier.size(20.dp)); Spacer(Modifier.width(8.dp)) }
        Text(text, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
}

@Composable
fun WelcomeScreen(account: AccountStore, google: GoogleAuthorizer, backup: BackupManager) {
    var email by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    if (email) { EmailAuthScreen(account, onBack = { email = false }); return }
    AppBackground {
        FillOrScroll(Modifier.systemBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Spacer(Modifier.weight(1f))
            Image(LocalPlatform.current.logo(), null, Modifier.size(110.dp).clip(RoundedCornerShape(26.dp)))
            Spacer(Modifier.height(20.dp))
            Text("Secure Card Wallet", fontSize = 30.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text("Your cards, passwords and notes — encrypted and backed up safely.", color = Dim, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp))
            Spacer(Modifier.height(24.dp)); Spacer(Modifier.weight(1f))
            error?.let { Text(it, color = Color(0xFFFF6B6B), textAlign = TextAlign.Center, modifier = Modifier.padding(8.dp)) }
            if (google.available) PrimaryButton(if (busy) "Connecting…" else "Continue with Google", Modifier.testTag("googleButton"), enabled = !busy, light = true, icon = Icons.Rounded.AccountCircle) {
                busy = true; error = null
                scope.launch {
                    try {
                        val token = google.accessToken(true) ?: throw AuthException("Google sign-in was cancelled.")
                        account.saveSession(FirebaseAuthRest.signInGoogle(token)); backup.setDrive(true)
                    } catch (e: Exception) { error = e.message } finally { busy = false }
                }
            }
            Spacer(Modifier.height(12.dp))
            PrimaryButton("Continue with Email", Modifier.testTag("emailButton"), icon = Icons.Rounded.Email) { email = true }
            Text("Already use the app on another device? Sign in the same way here. If that was with ${if (google.available) "Apple" else "Apple or Google"}, first add an email password there, in Settings → Sign-in methods.",
                fontSize = 13.sp, lineHeight = 1.4.em, color = Dim, textAlign = TextAlign.Center, modifier = Modifier.padding(top = 16.dp).testTag("otherDeviceHelp"))
            Text("By continuing you agree to keep your recovery code safe. We can't read your data.", fontSize = 12.sp, color = LocalContentColor.current.copy(alpha = 0.5f), textAlign = TextAlign.Center, modifier = Modifier.padding(top = 16.dp))
        }
    }
}

@Composable
fun EmailAuthScreen(account: AccountStore, onBack: () -> Unit) {
    var create by remember { mutableStateOf(true) }
    var email by remember { mutableStateOf("") }; var pw by remember { mutableStateOf("") }; var pw2 by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }; var info by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    fun submit() {
        if (busy) return
        error = null; info = null
        when {
            !Validation.email(email) -> error = "Enter a valid email address."
            create && !Validation.password(pw) -> error = "Password needs 8+ characters with letters and numbers."
            create && pw != pw2 -> error = "Passwords don't match."
            else -> { busy = true; scope.launch {
                try { account.saveSession(if (create) FirebaseAuthRest.signUp(email.trim(), pw) else FirebaseAuthRest.signIn(email.trim(), pw)) }
                catch (e: Exception) { error = e.message } finally { busy = false } } }
        }
    }
    LocalPlatform.current.BackHandler(onBack)
    AppBackground {
        Column(Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            TextButton(onClick = onBack) { Text("‹ Back") }
            Text(if (create) "Create account" else "Sign in", fontSize = 28.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
            OutlinedTextField(email, { email = it }, label = { Text("Email") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), modifier = Modifier.fillMaxWidth().onEnter(::submit).testTag("field.email"))
            OutlinedTextField(pw, { pw = it }, label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), modifier = Modifier.fillMaxWidth().onEnter(::submit).testTag("field.password"))
            if (create) {
                OutlinedTextField(pw2, { pw2 = it }, label = { Text("Confirm password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), modifier = Modifier.fillMaxWidth().onEnter(::submit))
                Text("At least 8 characters with letters and numbers.", fontSize = 12.sp, color = Dim)
            }
            error?.let { Text(it, color = Color(0xFFFF6B6B)) }; info?.let { Text(it, color = Color(0xFF34C759)) }
            PrimaryButton(if (busy) "Please wait…" else if (create) "Create account" else "Sign in", enabled = !busy, light = true, onClick = ::submit)
            TextButton(onClick = { create = !create; error = null }, modifier = Modifier.fillMaxWidth()) { Text(if (create) "Already have an account? Sign in" else "New here? Create an account") }
            if (!create) TextButton(onClick = {
                if (!Validation.email(email)) { error = "Enter your email first." } else scope.launch {
                    try { FirebaseAuthRest.resetPassword(email.trim()); info = "Password reset email sent." } catch (e: Exception) { error = e.message } }
            }, modifier = Modifier.fillMaxWidth()) { Text("Forgot password?") }
        }
    }
}

@Composable
fun RecoveryFlowScreen(account: AccountStore, backup: BackupManager, store: VaultStore, sync: SyncManager, shares: ShareCenter) {
    val uid = account.session?.uid ?: return
    var state by remember { mutableStateOf("checking") }
    var meta by remember { mutableStateOf<SyncManager.Meta?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    // Failing to check must never look like "nothing there": a new recovery code can't open the existing vault or backup.
    LaunchedEffect(uid, attempt) {
        state = "checking"
        state = try {
            meta = sync.remoteMeta(account)
            if (meta != null) "synced" else try { if (backup.driveOn && backup.findExisting(uid) != null) "restore" else "create" }
                catch (e: CancellationException) { throw e } catch (e: Exception) { "noDrive" }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { "noSync" }
    }
    when (state) {
        "checking" -> AppBackground { Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) { CircularProgressIndicator(); Text("Looking for a backup…", Modifier.padding(12.dp)) } }
        "synced" -> RestoreFromSyncScreen(meta!!, sync, shares, account, store, onFresh = { state = if (backup.driveOn) "restore" else "create" })
        "restore" -> RestoreScreen(account, backup, store, onFresh = { state = "create" })
        "noSync" -> CheckFailedScreen("We couldn't check whether you already have a synced vault. Check your internet connection and try again.",
            onRetry = { attempt++ }, other = "Use a different account", onOther = { account.signOut() })
        "noDrive" -> CheckFailedScreen("We couldn't check Google Drive for a backup. If you continue without it, you get a new recovery code, and an older backup there will be replaced.",
            onRetry = { attempt++ }, other = "Continue without the backup", onOther = { state = "create" })
        else -> RecoveryCreateScreen(account)
    }
}

@Composable
private fun CheckFailedScreen(message: String, onRetry: () -> Unit, other: String, onOther: () -> Unit) {
    AppBackground {
        FillOrScroll(Modifier.systemBarsPadding(), verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically)) {
            Icon(Icons.Rounded.CloudOff, null, Modifier.size(44.dp))
            Text("Can't check your account", fontSize = 28.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
            Text(message, color = Dim)
            PrimaryButton("Try again", Modifier.testTag("retryCheck"), light = true, onClick = onRetry)
            TextButton(onClick = onOther, modifier = Modifier.fillMaxWidth()) { Text(other) }
        }
    }
}

/** The code on two lines, broken between its groups. It gets smaller where a line wouldn't fit, because people copy it by hand. */
@Composable
fun RecoveryCodeText(code: String, size: Int, modifier: Modifier = Modifier) {
    val lines = code.split("-").chunked(3).joinToString("-\n") { it.joinToString("-") }
    BasicText(lines, modifier.clearAndSetSemantics { text = AnnotatedString(code) },
        style = TextStyle(LocalContentColor.current, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center),
        softWrap = false, maxLines = 2, autoSize = TextAutoSize.StepBased(minFontSize = 8.sp, maxFontSize = size.sp))
}

@Composable
fun RecoveryCreateScreen(account: AccountStore) {
    val code = remember { account.recoveryCode ?: RecoveryCode.generate() }
    var saved by remember { mutableStateOf(false) }; var verify by remember { mutableStateOf("") }
    val platform = LocalPlatform.current
    val last4 = code.takeLast(4)
    AppBackground {
        Column(Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(Icons.Rounded.Key, null, Modifier.size(44.dp))
            Text("Save your recovery code", fontSize = 28.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
            Text("Your backup is encrypted with this code. It's the only way to restore your data on a new device — we can't recover it for you.", color = Dim)
            Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(LocalContentColor.current.copy(alpha = 0.1f)).padding(18.dp), contentAlignment = Alignment.Center) {
                RecoveryCodeText(code, 20, Modifier.testTag("recoveryCode"))
            }
            val copy = @Composable { m: Modifier -> PrimaryButton("Copy", m, icon = Icons.Rounded.ContentCopy) { platform.copySecret("Recovery code", code, 120_000) } }
            val share = @Composable { m: Modifier -> if (platform.canShareText) PrimaryButton("Share", m, icon = Icons.Rounded.Share) {
                platform.shareText("Save recovery code", "Secure Card Wallet recovery code: $code") } }
            if (largeText) { copy(Modifier); share(Modifier) }
            else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { copy(Modifier.weight(1f)); share(Modifier.weight(1f)) }
            Row(Modifier.fillMaxWidth().toggleable(saved, role = Role.Checkbox) { saved = it }, verticalAlignment = Alignment.CenterVertically) {
                Checkbox(saved, null, Modifier.padding(12.dp)); Text("I saved my recovery code somewhere safe")
            }
            OutlinedTextField(verify, { verify = it.uppercase().take(4) }, label = { Text("Type the last 4 characters") }, singleLine = true, modifier = Modifier.fillMaxWidth())
            PrimaryButton("Continue", light = true, enabled = saved && RecoveryCode.normalize(verify) == last4) { account.storeRecoveryCode(code, true) }
        }
    }
}

@Composable
fun RestoreScreen(account: AccountStore, backup: BackupManager, store: VaultStore, onFresh: () -> Unit) {
    var code by remember { mutableStateOf("") }; var error by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    AppBackground {
        Column(Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(Icons.Rounded.CloudDownload, null, Modifier.size(44.dp))
            Text("Restore your wallet", fontSize = 28.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
            Text("We found an encrypted backup in Google Drive. Enter your recovery code to unlock it.", color = Dim)
            OutlinedTextField(code, { code = it }, label = { Text("Recovery code") }, singleLine = true, modifier = Modifier.fillMaxWidth().testTag("restoreCodeField"))
            error?.let { Text(it, color = Color(0xFFFF6B6B)) }
            PrimaryButton(if (busy) "Restoring…" else "Restore", light = true, enabled = !busy && RecoveryCode.isValid(code)) {
                busy = true; error = null
                scope.launch {
                    try { backup.restore(store, account, code); account.storeRecoveryCode(RecoveryCode.normalize(code).chunked(4).joinToString("-"), true) }
                    catch (e: Exception) { error = e.message } finally { busy = false }
                }
            }
            TextButton(onClick = onFresh, modifier = Modifier.fillMaxWidth()) { Text("Lost your code? Start fresh with a new one") }
        }
    }
}

/**
 * Signing out of this device, from Settings and from "Forgot PIN?" on the lock screen. It asks first, then saves what is here
 * to sync or the backup. When neither works it asks again, because signing out wipes this device.
 */
class SignOut(private val scope: CoroutineScope, private val save: suspend () -> Boolean, private val wipe: () -> Unit) {
    var asking by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var unsaved by mutableStateOf(false); private set

    fun ask() { if (!busy) asking = true }
    fun cancel() { asking = false; unsaved = false }
    fun saveAndLeave() { asking = false; if (busy) return; busy = true; scope.launch {
        // If the screen closes meanwhile, because the person got in after all, this stops here and nothing is wiped.
        val saved = try { save() } finally { busy = false }
        ensureActive()
        if (saved) wipe() else unsaved = true } }
    fun leaveAnyway() { unsaved = false; wipe() }
}

@Composable
fun rememberSignOut(store: VaultStore, lock: LockManager, account: AccountStore, backup: BackupManager, google: GoogleAuthorizer, sync: SyncManager): SignOut {
    val scope = rememberCoroutineScope()
    return remember { SignOut(scope, save = {
        while (sync.busy) delay(100)
        val synced = sync.syncNow(store, account); val backedUp = backup.driveOn && backup.autoBackup(store, account, sync)
        synced || backedUp || store.items.isEmpty() && !store.unreadable
    }, wipe = { store.eraseAll(); lock.resetPin(); lock.lock(); google.signOut(); account.signOut(); backup.setDrive(false) }) }
}

@Composable
fun SignOutDialogs(leave: SignOut, title: String, text: String) {
    if (leave.asking) AlertDialog(onDismissRequest = leave::cancel, title = { Text(title) }, text = { DialogText(text) },
        confirmButton = { TextButton(onClick = leave::saveAndLeave) { Text("Sign out", color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton(onClick = leave::cancel) { Text("Cancel") } })
    if (leave.unsaved) AlertDialog(onDismissRequest = leave::cancel, title = { Text("Your items aren't backed up") },
        text = { DialogText("We couldn't sync or back up just now. If you sign out, changes that are only on this device are lost.") },
        confirmButton = { TextButton(onClick = leave::leaveAnyway) { Text("Sign out anyway", color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton(onClick = leave::cancel) { Text("Stay signed in") } })
}

@Composable
fun BackupSettings(account: AccountStore, backup: BackupManager, store: VaultStore, google: GoogleAuthorizer, sync: SyncManager,
                    row: @Composable (androidx.compose.ui.graphics.vector.ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                    section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    val scope = rememberCoroutineScope(); val platform = LocalPlatform.current
    var showCode by remember(LocalTimesLeft.current) { mutableStateOf(false) }; var restoreMsg by remember { mutableStateOf<String?>(null) }
    section(if (google.available) "Encrypted backup" else "Recovery") {
        if (google.available) {
            row(Icons.Rounded.Cloud, "Google Drive", LocalContentColor.current, { NamedSwitch("Google Drive", backup.driveOn, Modifier.testTag("toggle.drive")) { on ->
                if (!on) backup.setDrive(false) else scope.launch {
                    val connected = try { google.accessToken(true) != null } catch (e: AuthException) { backup.status = e.message ?: ""; return@launch }
                    if (connected) { backup.setDrive(true); backup.autoBackup(store, account, sync) } else backup.status = "Google Drive wasn't connected."
                } } }, null)
            row(Icons.Rounded.CloudUpload, if (backup.busy) "Backing up…" else "Back up now", LocalContentColor.current, {}) { scope.launch { backup.backupNow(store, account) } }
            row(Icons.Rounded.CloudDownload, "Restore from backup", LocalContentColor.current, {}) {
                scope.launch { restoreMsg = try { backup.restore(store, account) } catch (e: Exception) { e.message } }
            }
        }
        row(Icons.Rounded.Key, "View recovery code", LocalContentColor.current, {}) { showCode = true }
        if (google.available) {
            val last = if (backup.lastBackup > 0) "Last backup " + platform.relativeTime(backup.lastBackup) else "Not backed up yet"
            Text(backup.status.ifBlank { last }, fontSize = 12.sp, color = Dim, modifier = Modifier.padding(bottom = 8.dp).testTag("backupStatus"))
        }
    }
    if (showCode) AlertDialog(onDismissRequest = { showCode = false }, title = { Text("Recovery code") },
        text = { RecoveryCodeText(account.recoveryCode ?: "", 18) },
        confirmButton = { TextButton(onClick = { platform.copySecret("Recovery code", account.recoveryCode ?: "", 120_000); showCode = false }) { Text("Copy") } },
        dismissButton = { TextButton(onClick = { showCode = false }) { Text("Close") } })
    restoreMsg?.let { m -> AlertDialog(onDismissRequest = { restoreMsg = null }, title = { Text("Restore") }, text = { DialogText(m) }, confirmButton = { TextButton(onClick = { restoreMsg = null }) { Text("OK") } }) }
}

@Composable
fun AppearanceSettings(row: @Composable (androidx.compose.ui.graphics.vector.ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                    section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    val platform = LocalPlatform.current; val themeSettings = LocalThemeSettings.current
    var themePicker by remember { mutableStateOf(false) }; var iconPicker by remember { mutableStateOf(false) }; var currentIcon by remember { mutableStateOf(platform.currentIcon()) }
    section("Appearance") {
        row(Icons.Rounded.Contrast, "Theme", LocalContentColor.current, { Text(LocalThemeSettings.current.style.title.substringBefore(" ") + " " + LocalThemeSettings.current.style.title.split(" ")[1] + " · " + LocalThemeSettings.current.mode.title, color = Dim, fontSize = 13.sp) }) { themePicker = true }
        if (platform.icons.isNotEmpty()) row(Icons.Rounded.Palette, "App icon", LocalContentColor.current, { Text(currentIcon, color = Dim) }) { iconPicker = true }
    }
    if (themePicker) ThemePickerDialog(themeSettings) { themePicker = false }
    if (iconPicker) AlertDialog(onDismissRequest = { iconPicker = false }, title = { Text("App icon") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) { platform.icons.chunked(4).forEach { rowIcons ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) { rowIcons.forEach { o ->
                Column(Modifier.weight(1f).clickable { platform.setIcon(o.id); currentIcon = o.id; iconPicker = false }, horizontalAlignment = Alignment.CenterHorizontally) {
                    Image(o.preview(), o.name, Modifier.size(54.dp).clip(RoundedCornerShape(14.dp)))
                    TextThatFits(1.15f) { Text(o.name, fontSize = 11.sp, maxLines = 1, softWrap = false, color = if (o.id == currentIcon) Color(0xFF64A0FF) else LocalContentColor.current) }
                } } }
        } }
    }, confirmButton = { TextButton(onClick = { iconPicker = false }) { Text("Done") } })
}

@Composable
fun AccountSettings(account: AccountStore, backup: BackupManager, store: VaultStore, google: GoogleAuthorizer, lock: LockManager, sync: SyncManager, shares: ShareCenter,
                    row: @Composable (androidx.compose.ui.graphics.vector.ImageVector, String, Color, (@Composable () -> Unit), (() -> Unit)?) -> Unit,
                    section: @Composable (String, @Composable ColumnScope.() -> Unit) -> Unit) {
    val scope = rememberCoroutineScope(); var confirmDelete by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }; var deleteError by remember { mutableStateOf<String?>(null) }; var reauth by remember { mutableStateOf(false) }
    // Runs to the end even if this screen closes.
    fun deleteAccount() { if (deleting) return; deleting = true; deleteError = null; scope.launch { withContext(NonCancellable) {
        while (backup.busy) delay(100)
        val outcome = sync.paused { shares.paused { AccountDeletion.run(prepare = account::deletionAccess,
            removeData = { a ->
                shares.deleteAll(a.uid, a.email, a.token); sync.deleteRemote(a.uid, a.token)
                // The person's own Drive. If Google refuses, that mustn't keep them from deleting the account.
                if (backup.driveOn) runCatching { backup.drive.delete(a.uid) } },
            deleteAuth = account::deleteAuthAccount,
            wipeLocal = { store.eraseAll(); lock.resetPin(); lock.lock(); google.signOut(); backup.setDrive(false) }) } }
        when (outcome) {
            is AccountDeletion.Outcome.NeedsReauth -> reauth = true
            is AccountDeletion.Outcome.Failed -> deleteError = outcome.message
            else -> {}
        }
        deleting = false } } }
    val s = account.session
    val leave = rememberSignOut(store, lock, account, backup, google, sync)
    section("Account") {
        row(Icons.Rounded.Person, s?.email?.ifBlank { "Signed in" } ?: "Signed in", LocalContentColor.current, { Text(s?.provider ?: "", color = Dim, fontSize = 13.sp) }, null)
        row(Icons.AutoMirrored.Rounded.Logout, if (leave.busy) "Backing up…" else "Back up & sign out", LocalContentColor.current, {}) { leave.ask() }
        row(Icons.Rounded.PersonRemove, if (deleting) "Deleting account…" else "Delete account", Color(0xFFFF6B6B), {}) { if (!deleting) confirmDelete = true }
        deleteError?.let { Text(it, fontSize = 12.sp, color = Color(0xFFFFA94D), modifier = Modifier.padding(bottom = 8.dp).testTag("deleteError")) }
    }
    SignOutDialogs(leave, "Sign out?", "Items on this device are removed. They stay synced to your account and come back when you sign in with your recovery code.")
    if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false }, title = { Text("Delete your account?") },
        text = { DialogText("This deletes your account, its synced items, your Google Drive backup and everything on this device. It can't be undone.") },
        confirmButton = { TextButton(onClick = { confirmDelete = false; deleteAccount() }) { Text("Delete", color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Cancel") } })
    if (reauth) ReauthDialog(account, google, onDismiss = { reauth = false }) { reauth = false; deleteAccount() }
}

/** Asks the person to confirm their sign-in again before the account is deleted (Firebase requires a recent sign-in). */
@Composable
fun ReauthDialog(account: AccountStore, google: GoogleAuthorizer, onDismiss: () -> Unit, onConfirmed: () -> Unit) {
    val scope = rememberCoroutineScope()
    var pw by remember { mutableStateOf("") }; var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { account.refreshProviders() }
    val s = account.session
    val hasPassword = "password" in account.providers || (account.providers.isEmpty() && s?.provider == "Email")
    val hasGoogle = "google.com" in account.providers || s?.provider == "Google"
    AlertDialog(onDismissRequest = onDismiss, title = { Text("Confirm it's you") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("For your security, confirm it's you to delete ${s?.email?.ifBlank { null } ?: "this account"}. Your account hasn't been deleted yet.")
            if (hasPassword) OutlinedTextField(pw, { pw = it }, label = { Text("Password") }, singleLine = true,
                visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                modifier = Modifier.fillMaxWidth().testTag("reauthPassword"))
            if (hasGoogle) OutlinedButton(onClick = { scope.launch { error = account.reauthenticateGoogle(google); if (error == null) onConfirmed() } },
                enabled = !account.busy, modifier = Modifier.fillMaxWidth()) { Text("Confirm with Google") }
            if (account.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
            error?.let { Text(it, color = Color(0xFFFFA94D), fontSize = 13.sp, modifier = Modifier.testTag("reauthError")) }
        }
    }, confirmButton = { if (hasPassword) TextButton(onClick = { scope.launch { error = account.reauthenticatePassword(pw); if (error == null) onConfirmed() } },
            enabled = pw.isNotEmpty() && !account.busy, modifier = Modifier.testTag("reauthConfirm")) { TextThatFits(1.3f) { Text("Confirm and delete", color = Color(0xFFFF6B6B)) } } },
       dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } })
}
