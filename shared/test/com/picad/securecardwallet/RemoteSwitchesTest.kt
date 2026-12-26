package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class RemoteSwitchesTest {
    private class Memory : Prefs {
        val m = mutableMapOf<String, Any?>()
        override fun getString(key: String, default: String?) = m[key] as? String ?: default
        override fun getBoolean(key: String, default: Boolean) = m[key] as? Boolean ?: default
        override fun getLong(key: String, default: Long) = m[key] as? Long ?: default
        override fun edit() = object : Prefs.Editor {
            override fun putString(key: String, value: String?) = apply { m[key] = value }
            override fun putBoolean(key: String, value: Boolean) = apply { m[key] = value }
            override fun putLong(key: String, value: Long) = apply { m[key] = value }
            override fun remove(key: String) = apply { m.remove(key) }
            override fun apply() {}
            override fun commit() = true
        }
    }

    @Test fun defaultsToOn() {
        assertTrue(RemoteSwitches.value("sync", Memory()))
        assertTrue(RemoteSwitches.value("sync", null))
    }
    @Test fun appliesKnownSwitchesOnly() {
        val p = Memory()
        RemoteSwitches.apply("""{"sync": false, "sharing": true, "other": false}""", p)
        assertFalse(RemoteSwitches.value("sync", p)); assertTrue(RemoteSwitches.value("sharing", p))
        assertFalse(("switch.other" in p.m))
    }
    @Test fun ignoresBadFilesAndKeepsLastValue() {
        val p = Memory()
        RemoteSwitches.apply("""{"sync": false}""", p)
        RemoteSwitches.apply("<html>not json", p)
        RemoteSwitches.apply("""{"sync": "yes", "sharing": 0}""", p)
        assertFalse(RemoteSwitches.value("sync", p)); assertTrue(RemoteSwitches.value("sharing", p))
    }
}
