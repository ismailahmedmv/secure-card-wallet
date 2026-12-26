package com.picad.securecardwallet

import android.content.SharedPreferences
import org.junit.Assert.*
import org.junit.Test

class RemoteSwitchesTest {
    /** In-memory SharedPreferences, enough for RemoteSwitches. */
    private class Prefs : SharedPreferences {
        val m = mutableMapOf<String, Any?>()
        override fun getAll() = m
        override fun getString(k: String?, d: String?) = m[k] as? String ?: d
        override fun getStringSet(k: String?, d: MutableSet<String>?) = d
        override fun getInt(k: String?, d: Int) = m[k] as? Int ?: d
        override fun getLong(k: String?, d: Long) = m[k] as? Long ?: d
        override fun getFloat(k: String?, d: Float) = m[k] as? Float ?: d
        override fun getBoolean(k: String?, d: Boolean) = m[k] as? Boolean ?: d
        override fun contains(k: String?) = m.containsKey(k)
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            val pending = mutableMapOf<String, Any?>()
            override fun putString(k: String?, v: String?) = apply { pending[k!!] = v }
            override fun putStringSet(k: String?, v: MutableSet<String>?) = apply { pending[k!!] = v }
            override fun putInt(k: String?, v: Int) = apply { pending[k!!] = v }
            override fun putLong(k: String?, v: Long) = apply { pending[k!!] = v }
            override fun putFloat(k: String?, v: Float) = apply { pending[k!!] = v }
            override fun putBoolean(k: String?, v: Boolean) = apply { pending[k!!] = v }
            override fun remove(k: String?) = apply { pending[k!!] = null }
            override fun clear() = apply { m.clear() }
            override fun commit(): Boolean { apply(); return true }
            override fun apply() { m.putAll(pending) }
        }
    }

    @Test fun defaultsToOn() {
        assertTrue(RemoteSwitches.value("sync", Prefs()))
        assertTrue(RemoteSwitches.value("sync", null))
    }
    @Test fun appliesKnownSwitchesOnly() {
        val p = Prefs()
        RemoteSwitches.apply("""{"sync": false, "sharing": true, "other": false}""", p)
        assertFalse(RemoteSwitches.value("sync", p)); assertTrue(RemoteSwitches.value("sharing", p))
        assertFalse(p.contains("switch.other"))
    }
    @Test fun ignoresBadFilesAndKeepsLastValue() {
        val p = Prefs()
        RemoteSwitches.apply("""{"sync": false}""", p)
        RemoteSwitches.apply("<html>not json", p)
        RemoteSwitches.apply("""{"sync": "yes", "sharing": 0}""", p)
        assertFalse(RemoteSwitches.value("sync", p)); assertTrue(RemoteSwitches.value("sharing", p))
    }
}
