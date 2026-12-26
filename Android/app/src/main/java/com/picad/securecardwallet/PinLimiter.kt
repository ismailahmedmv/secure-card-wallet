package com.picad.securecardwallet

/** Small key-value store for the limiter, so it can be tested without Android. */
interface LongStore { fun get(key: String): Long; fun put(values: Map<String, Long>) }

/**
 * Slows down PIN guessing. A 4-digit PIN has only 10,000 values, so after 5 wrong tries each further miss makes the
 * person wait: 30 s, then doubling up to an hour (same schedule as iOS). The count is stored, so closing the app doesn't
 * reset it. `uptime` is milliseconds since the phone started, including sleep: unlike the clock, nobody can set it forward.
 */
class PinLimiter(private val store: LongStore, private val uptime: () -> Long) {
    val failed get() = store.get(FAILED).toInt()

    fun secondsLeft(): Int {
        val wait = store.get(WAIT); if (wait == 0L) return 0
        val now = uptime()
        // The phone restarted: we can't tell how long it was off, so the wait starts again.
        if (now < store.get(START)) store.put(mapOf(START to now))
        return ((wait - (now - store.get(START))).coerceAtLeast(0) + 999).div(1000).toInt()
    }
    fun miss() {
        val n = failed + 1
        store.put(mapOf(FAILED to n.toLong(), WAIT to waitAfter(n), START to uptime()))
    }
    fun reset() = store.put(mapOf(FAILED to 0, WAIT to 0, START to 0))

    companion object {
        private const val FAILED = "pin.failed"; private const val WAIT = "pin.wait"; private const val START = "pin.waitStart"
        fun waitAfter(failures: Int): Long = if (failures < 5) 0 else minOf(30_000L shl minOf(failures - 5, 7), 3_600_000L)
        fun message(seconds: Int) = "Too many attempts. Try again in " + (if (seconds < 60) "$seconds s" else "${(seconds + 59) / 60} min") + "."
    }
}
