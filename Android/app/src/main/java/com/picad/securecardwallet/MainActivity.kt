package com.picad.securecardwallet

import android.os.Bundle
import android.os.SystemClock
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricPrompt
import androidx.compose.runtime.CompositionLocalProvider
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.Scope
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.tasks.await
import java.io.File

class MainActivity : FragmentActivity(), GoogleAuthorizer {
    private lateinit var store: VaultStore
    private lateinit var lock: LockManager
    private lateinit var account: AccountStore
    private lateinit var backup: BackupManager
    private lateinit var sync: SyncManager
    private lateinit var shares: ShareCenter
    private lateinit var theme: ThemeSettings
    private var pending: CompletableDeferred<String?>? = null

    private val consent = registerForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { res ->
        val d = pending; pending = null
        if (res.resultCode == RESULT_CANCELED && res.data == null) { d?.complete(null); return@registerForActivityResult }
        try { d?.complete(Identity.getAuthorizationClient(this).getAuthorizationResultFromIntent(res.data).accessToken) }
        catch (e: ApiException) {
            if (GoogleAuthErrors.isCancel(e.statusCode)) d?.complete(null) else d?.completeExceptionally(AuthException(GoogleAuthErrors.message(e.statusCode)))
        } catch (e: Exception) { d?.completeExceptionally(AuthException(GoogleAuthErrors.message(null))) }
    }

    private fun request() = AuthorizationRequest.builder()
        .setRequestedScopes(listOf(Scope(DRIVE_SCOPE), Scope("email"), Scope("profile"), Scope("openid"))).build()

    override suspend fun accessToken(interactive: Boolean): String? {
        // Silent (non-interactive) callers such as background backup still get null on failure;
        // interactive sign-in surfaces the real reason instead of "cancelled".
        val result = try { Identity.getAuthorizationClient(this).authorize(request()).await() }
            catch (e: ApiException) {
                if (!interactive || GoogleAuthErrors.isCancel(e.statusCode)) return null
                throw AuthException(GoogleAuthErrors.message(e.statusCode))
            } catch (e: Exception) {
                if (!interactive) return null
                throw AuthException(GoogleAuthErrors.message(null))
            }
        if (!result.hasResolution()) return result.accessToken
        if (!interactive) return null
        val d = CompletableDeferred<String?>(); pending = d
        consent.launch(IntentSenderRequest.Builder(result.pendingIntent!!.intentSender).build())
        return d.await()
    }

    override fun signOut() {
        runCatching { Identity.getSignInClient(this).signOut() }   // so the next sign-in can choose another account
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (!packageName.endsWith(".qa")) window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        val prefs = AndroidPrefs(getSharedPreferences("scw", MODE_PRIVATE))
        val sealer = AesGcm(KeystoreKey.getOrCreate())
        store = VaultStore(File(filesDir, "vault.sealed"), sealer, prefs = prefs)
        lock = LockManager(prefs, SystemClock::elapsedRealtime)
        account = AccountStore(prefs, SecurePrefs(prefs, sealer))
        backup = BackupManager(prefs, DriveBackupProvider(this))
        sync = SyncManager(prefs); shares = ShareCenter(); theme = ThemeSettings(prefs)
        val platform = AndroidPlatform(this)
        setContent {
            CompositionLocalProvider(LocalPlatform provides platform) { VaultApp(store, lock, account, backup, this, sync, shares, theme, onBiometric = ::biometric) }
        }
        if (savedInstanceState == null) deleteScanPhoto(this)
    }

    override fun onStart() {
        super.onStart()
        if (ScanVisit.expired) { ScanVisit.end(); deleteScanPhoto(this); lock.lock() }
        if (account.recoveryReady && lock.hasPin && !lock.unlocked && lock.biometricEnabled) biometric()   // when the app is opened, and when someone comes back to it
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations && pending == null && !ScanVisit.open) lock.lock()
    }

    private fun biometric() {
        if (BiometricManager.from(this).canAuthenticate(BIOMETRIC_WEAK) != BiometricManager.BIOMETRIC_SUCCESS) return
        BiometricPrompt(this, ContextCompat.getMainExecutor(this), object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) { lock.unlockedByBiometrics() }
        }).authenticate(
            BiometricPrompt.PromptInfo.Builder().setTitle("Unlock Secure Card Wallet").setNegativeButtonText("Use PIN").setAllowedAuthenticators(BIOMETRIC_WEAK).build()
        )
    }
}
