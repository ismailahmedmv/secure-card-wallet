package com.picad.securecardwallet

/** Decides when to lock. Call [shouldLock] every second or so; it remembers when the window lost focus. */
class AutoLock(val idleLimitMs: Long = 5 * 60_000, val awayLimitMs: Long = 2 * 60_000) {
    private var awaySince: Long? = null

    fun shouldLock(minimized: Boolean, focused: Boolean, idleMs: Long, nowMs: Long): Boolean {
        val since = if (focused) null else awaySince ?: nowMs
        awaySince = since
        return minimized || idleMs >= idleLimitMs || (since != null && nowMs - since >= awayLimitMs)
    }
}
