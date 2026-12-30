package com.picad.securecardwallet

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.text.format.DateUtils
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.core.view.WindowCompat
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/** The Android side of [Platform]. */
class AndroidPlatform(private val ctx: Context) : Platform {
    /** False on phones without a fingerprint or face sensor. */
    override val hasBiometrics = BiometricManager.from(ctx).canAuthenticate(BIOMETRIC_WEAK) != BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE
    override val biometricsReady get() = BiometricManager.from(ctx).canAuthenticate(BIOMETRIC_WEAK) == BiometricManager.BIOMETRIC_SUCCESS
    override val canShareText = true
    override val keyStorage = "held in the Android Keystore"
    override val appVersion: String = ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName.orEmpty() +
        if (BuildConfig.BUILD_NUMBER.isEmpty()) "" else " (${BuildConfig.BUILD_NUMBER})"
    override val icons = AppIcons.all.map { o -> IconChoice(o.id, o.name) { painterResource(o.preview) } }

    private val settings = ctx.getSharedPreferences("scw", Context.MODE_PRIVATE)
    override val canReportCrashes = true
    override fun crashReportsOn() = CrashReporting.userEnabled(settings)
    override fun setCrashReports(on: Boolean) = CrashReporting.setUserEnabled(ctx.applicationContext, settings, on)
    override fun currentIcon() = AppIcons.current(ctx)
    override fun setIcon(id: String) = AppIcons.set(ctx, id)
    override fun relativeTime(millis: Long) = if (System.currentTimeMillis() - millis < 60_000) "Just now" else DateUtils.getRelativeTimeSpanString(millis).toString()

    override fun copySecret(label: String, value: String, clearAfterMs: Long) {
        val cm = ctx.getSystemService(ClipboardManager::class.java)
        val clip = ClipData.newPlainText(label, value)
        val sensitive = if (Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE"
        clip.description.extras = PersistableBundle().apply { putBoolean(sensitive, true) }
        cm.setPrimaryClip(clip)
        val copied = cm.primaryClipDescription?.timestamp
        clearing?.let(handler::removeCallbacks)   // the newest copy gets its full time
        clearing = Runnable { runCatching { clearSecret(cm, copied) } }.also { handler.postDelayed(it, clearAfterMs) }
    }
    private val handler = Handler(Looper.getMainLooper())
    private var clearing: Runnable? = null

    /** Leaves the clipboard alone when it visibly holds something newer. Compares times, because reading the content would show a "pasted" notice. */
    private fun clearSecret(cm: ClipboardManager, copied: Long?) {
        // From Android 10 only the app in front can look, so this is null in the background. A secret mustn't stay behind then, so it still clears.
        val now = cm.primaryClipDescription?.timestamp
        if (copied != null && now != null && now != copied) return
        if (Build.VERSION.SDK_INT >= 28) cm.clearPrimaryClip() else cm.setPrimaryClip(ClipData.newPlainText("", ""))
    }
    override fun shareText(title: String, text: String) =
        ctx.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), title))

    @Composable override fun logo(): Painter = painterResource(R.drawable.icon_preview_midnight)
    @Composable override fun BackHandler(onBack: () -> Unit) = androidx.activity.compose.BackHandler(onBack = onBack)
    @Composable override fun ScanControls(item: VaultItem, onChange: (VaultItem) -> Unit) = CameraAndNfcControls(item, onChange)
    override val canRemind = true
    override fun remindOn(days: List<java.time.LocalDate>) = Reminders.set(ctx.applicationContext, days)
    @Composable override fun reminderPermission(onAnswer: (Boolean) -> Unit): () -> Unit {
        val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { onAnswer(it && Reminders.allowed(ctx)) }
        return { if (Reminders.mustAsk(ctx)) launcher.launch(Manifest.permission.POST_NOTIFICATIONS) else onAnswer(Reminders.allowed(ctx)) }
    }
    override val canKeepBright = true
    @Composable override fun KeepBright() {
        val window = (LocalView.current.context as? Activity)?.window ?: return
        fun set(brightness: Float) { window.attributes = window.attributes.apply { screenBrightness = brightness } }
        DisposableEffect(window) { set(WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL); onDispose { set(WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE) } }
    }
    @Composable override fun WindowChrome(palette: Palette) {
        val view = LocalView.current
        if (!view.isInEditMode) SideEffect {
            (view.context as? Activity)?.window?.let { w ->
                WindowCompat.getInsetsController(w, view).apply { isAppearanceLightStatusBars = !palette.dark; isAppearanceLightNavigationBars = !palette.dark }
            }
        }
    }
}

/** [Prefs] on top of SharedPreferences. */
class AndroidPrefs(private val sp: SharedPreferences) : Prefs {
    override fun getString(key: String, default: String?) = sp.getString(key, default)
    override fun getBoolean(key: String, default: Boolean) = sp.getBoolean(key, default)
    override fun getLong(key: String, default: Long) = sp.getLong(key, default)
    override fun edit(): Prefs.Editor = object : Prefs.Editor {
        private val e = sp.edit()
        override fun putString(key: String, value: String?) = apply { e.putString(key, value) }
        override fun putBoolean(key: String, value: Boolean) = apply { e.putBoolean(key, value) }
        override fun putLong(key: String, value: Long) = apply { e.putLong(key, value) }
        override fun remove(key: String) = apply { e.remove(key) }
        override fun apply() = e.apply()
        override fun commit() = e.commit()
    }
}

object KeystoreKey {
    private const val ALIAS = "scw.key"
    fun getOrCreate(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val kg = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        kg.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        return kg.generateKey()
    }
}

/** Launcher icon variants backed by activity-aliases in the manifest. */
data class AndroidIcon(val id: String, val name: String, val preview: Int)
object AppIcons {
    val all = listOf(
        AndroidIcon("Midnight", "Midnight", R.drawable.icon_preview_midnight), AndroidIcon("Ocean", "Ocean", R.drawable.icon_preview_ocean),
        AndroidIcon("Emerald", "Emerald", R.drawable.icon_preview_emerald), AndroidIcon("Sunset", "Sunset", R.drawable.icon_preview_sunset),
        AndroidIcon("Rose", "Rose", R.drawable.icon_preview_rose), AndroidIcon("Graphite", "Graphite", R.drawable.icon_preview_graphite),
        AndroidIcon("Aurora", "Aurora", R.drawable.icon_preview_aurora), AndroidIcon("Gold", "Gold", R.drawable.icon_preview_gold),
    )
    fun current(ctx: Context) = ctx.getSharedPreferences("scw", Context.MODE_PRIVATE).getString("icon", "Midnight")!!
    fun set(ctx: Context, id: String) {
        val pm = ctx.packageManager
        all.forEach { o ->
            pm.setComponentEnabledSetting(ComponentName(ctx, "${ctx.packageName}.Icon${o.id}"),
                if (o.id == id) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP)
        }
        ctx.getSharedPreferences("scw", Context.MODE_PRIVATE).edit().putString("icon", id).apply()
    }
}
