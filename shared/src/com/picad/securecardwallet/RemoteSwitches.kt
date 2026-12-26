package com.picad.securecardwallet

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Remote switches: turn a cloud feature off for everyone without shipping a new build,
 * for example if a sync or sharing bug could damage data.
 *
 * The app reads a static file on its own website (site/public/switches.json, deployed
 * with Firebase Hosting). The request sends nothing about the user: no account, no
 * cookies, no ids. If the file can't be read, the last known values stay (default: on).
 */
object RemoteSwitches {
    const val URL_STRING = "https://card-wallet-c992e.web.app/switches.json"
    val known = listOf("sync", "sharing")
    @Volatile private var prefs: Prefs? = null
    private var changes by mutableIntStateOf(0)   // read with every value, so an open screen notices a new one

    val sync get() = value("sync")
    val sharing get() = value("sharing")

    fun init(p: Prefs) { prefs = p }
    fun value(key: String, p: Prefs? = prefs) = changes.let { p?.getBoolean("switch.$key", true) ?: true }

    /** Stores the known switches found in the file. Unknown keys and non-true/false values are ignored. */
    fun apply(json: String, p: Prefs? = prefs) {
        val o = runCatching { JSONObject(json) }.getOrNull() ?: return
        val edit = p?.edit() ?: return
        for (k in known) (o.opt(k) as? Boolean)?.let { edit.putBoolean("switch.$k", it) }
        edit.apply(); changes++
    }

    /** Blocking; call off the main thread. */
    fun refresh() {
        runCatching {
            val c = URL(URL_STRING).openConnection() as HttpURLConnection
            c.connectTimeout = 10_000; c.readTimeout = 10_000; c.useCaches = false
            try { if (c.responseCode == 200) apply(c.inputStream.bufferedReader().use { it.readText() }) } finally { c.disconnect() }
        }
    }
}
