package com.picad.securecardwallet

/**
 * Removes anything that could be secret or personal from free text in a crash report
 * (exception messages). Pure Kotlin, no Android imports, so the future Windows
 * (Compose Desktop) build can reuse it and it runs in plain unit tests.
 */
object CrashScrubber {
    private val rules = listOf(
        // email addresses
        Regex("""[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}""", RegexOption.IGNORE_CASE) to "[email]",
        // URLs (may carry tokens, ids or file names)
        Regex("""[a-z][a-z0-9+.-]*://\S+""", RegexOption.IGNORE_CASE) to "[url]",
        // long base64 / hex / JWT-like strings: keys, tokens, ciphertext, ids
        Regex("""[A-Za-z0-9_\-+/=.]{24,}""") to "[redacted]",
        // any run of 3+ digits, also with spaces or dashes: card numbers, CVV, PINs, dates
        Regex("""\d(?:[ -]?\d){2,}""") to "[number]",
    )

    fun scrub(text: String?): String? {
        if (text == null) return null
        var s: String = text
        for ((re, sub) in rules) s = re.replace(s, sub)
        return if (s.length > 500) s.take(500) + "…" else s
    }
}
