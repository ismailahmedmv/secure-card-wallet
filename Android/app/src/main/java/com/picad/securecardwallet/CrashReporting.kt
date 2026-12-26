package com.picad.securecardwallet

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import io.sentry.Sentry
import io.sentry.SentryEvent
import io.sentry.SentryOptions
import io.sentry.android.core.SentryAndroid

/**
 * Crash and error reporting (Sentry).
 *
 * What a report holds: the crash type, the stack trace (class, method and line),
 * app version, Android version and device model. Nothing else.
 * What a report never holds: vault contents, card numbers, passwords, notes, PINs,
 * recovery codes, email addresses, account ids, keys or tokens, screenshots, the
 * view hierarchy, network URLs, or the user's IP address.
 *
 * Off in debuggable builds, when no DSN is set, and when the user turns off
 * "Send crash reports" in Settings.
 */
object CrashReporting {
    const val PREF_KEY = "crashReports"

    fun userEnabled(prefs: SharedPreferences) = prefs.getBoolean(PREF_KEY, true)

    fun setUserEnabled(context: Context, prefs: SharedPreferences, on: Boolean) {
        prefs.edit().putBoolean(PREF_KEY, on).apply()
        if (on) start(context, prefs) else Sentry.close()
    }

    fun start(context: Context, prefs: SharedPreferences) {
        val dsn = BuildConfig.SENTRY_DSN.trim()
        val debuggable = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        if (!dsn.startsWith("https://") || debuggable || !userEnabled(prefs) || Sentry.isEnabled()) return
        SentryAndroid.init(context) { o ->
            o.dsn = dsn
            o.environment = if (context.packageName.endsWith(".qa")) "qa" else "production"
            // Privacy: no personal data, no pictures of the screen, no UI or network trails.
            o.isSendDefaultPii = false
            o.isAttachScreenshot = false
            o.isAttachViewHierarchy = false
            o.isEnableUserInteractionBreadcrumbs = false
            o.isEnableUserInteractionTracing = false
            o.isEnableActivityLifecycleBreadcrumbs = false
            o.isEnableAppComponentBreadcrumbs = false
            o.isEnableSystemEventBreadcrumbs = false
            o.isEnableNetworkEventBreadcrumbs = false
            o.isEnableAppLifecycleBreadcrumbs = false
            o.isEnableAutoActivityLifecycleTracing = false
            o.isCollectAdditionalContext = false
            o.tracesSampleRate = null
            o.sessionReplay.sessionSampleRate = null
            o.sessionReplay.onErrorSampleRate = null
            // What we do want: crashes, ANRs (app not responding), and the crash-free rate.
            o.isAnrEnabled = true
            o.isEnableAutoSessionTracking = true
            o.beforeBreadcrumb = SentryOptions.BeforeBreadcrumbCallback { _, _ -> null }
            o.beforeSend = SentryOptions.BeforeSendCallback { event, _ -> scrub(event) }
        }
    }

    /** Last line of defence before anything leaves the device. */
    fun scrub(e: SentryEvent): SentryEvent {
        e.user = null
        e.request = null
        e.serverName = null
        e.breadcrumbs = null
        e.extras = null
        e.message?.let { m -> m.formatted = CrashScrubber.scrub(m.formatted); m.message = CrashScrubber.scrub(m.message); m.params = null }
        e.exceptions?.forEach { it.value = CrashScrubber.scrub(it.value) }
        return e
    }
}
