package com.picad.securecardwallet

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.Socket
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

class DesktopGoogleTest {
    private class MemoryPrefs : Prefs {
        val values = ConcurrentHashMap<String, Any>()
        override fun getString(key: String, default: String?) = values[key] as String? ?: default
        override fun getBoolean(key: String, default: Boolean) = values[key] as Boolean? ?: default
        override fun getLong(key: String, default: Long) = values[key] as Long? ?: default
        override fun edit() = object : Prefs.Editor {
            override fun putString(key: String, value: String?) = apply { if (value == null) values.remove(key) else values[key] = value }
            override fun putBoolean(key: String, value: Boolean) = apply { values[key] = value }
            override fun putLong(key: String, value: Long) = apply { values[key] = value }
            override fun remove(key: String) = apply { values.remove(key) }
            override fun apply() {}
            override fun commit() = true
        }
    }

    private val all = "openid $DRIVE_SCOPE https://www.googleapis.com/auth/userinfo.email"
    private val secure = SecurePrefs(MemoryPrefs(), null)
    private val posts = CopyOnWriteArrayList<Pair<String, Map<String, String>>>()
    private var now = 1_000_000L
    private var reply: (Map<String, String>) -> Http.Resp = { tokens("access-1", "refresh-1") }

    private fun tokens(access: String, refresh: String? = null, scope: String = all) =
        Http.Resp(200, """{"access_token":"$access","expires_in":3600,"scope":"$scope","token_type":"Bearer"${refresh?.let { ",\"refresh_token\":\"$it\"" } ?: ""}}""")
    private fun google(id: String = "client", secret: String = "", limit: Long = 5000, browser: (String) -> Unit = { fail("The browser must not open") }) =
        DesktopGoogle(id, secret, secure, browser, post = { url, f -> posts += url to f; reply(f) }, clock = { now }, waitLimitMs = limit)

    private fun query(url: String) = url.substringAfter('?').split('&').associate { it.substringBefore('=') to URLDecoder.decode(it.substringAfter('='), "UTF-8") }
    private fun get(url: String): Http.Resp {
        val c = URI(url).toURL().openConnection(Proxy.NO_PROXY) as HttpURLConnection
        c.connectTimeout = 3000; c.readTimeout = 3000
        return Http.Resp(c.responseCode, (if (c.responseCode < 400) c.inputStream else c.errorStream).use { it.readBytes().decodeToString() })
    }
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    /** Plays the browser on its own thread, as the real one is a separate program. */
    private fun browser(play: (Map<String, String>) -> Unit): (String) -> Unit = { url -> thread(isDaemon = true) { play(query(url)) } }
    private fun approve(q: Map<String, String>, code: String = "code-1") = get("${q["redirect_uri"]}/?state=${enc(q.getValue("state"))}&code=${enc(code)}&scope=x")
    private fun authError(work: suspend () -> Unit): AuthException = runBlocking {
        try { work(); throw AssertionError("Expected an AuthException") } catch (e: AuthException) { e }
    }

    @Test fun signsInWithPkce() = runBlocking {
        val asked = CompletableFuture<Map<String, String>>(); val page = CompletableFuture<Http.Resp>()
        val g = google(browser = browser { q -> asked.complete(q); page.complete(approve(q, "4/a+b")) })
        assertEquals("access-1", g.accessToken(true))
        val q = asked.get(3, TimeUnit.SECONDS); val (url, f) = posts.single()
        assertEquals("https://oauth2.googleapis.com/token", url)
        assertEquals("S256", q["code_challenge_method"])
        assertEquals(q["code_challenge"], Base64.getUrlEncoder().withoutPadding().encodeToString(MessageDigest.getInstance("SHA-256").digest(f.getValue("code_verifier").toByteArray())))
        assertEquals(setOf(DRIVE_SCOPE, "email", "profile", "openid"), q.getValue("scope").split(' ').toSet())
        assertTrue(q.getValue("redirect_uri").matches(Regex("http://127\\.0\\.0\\.1:\\d+")))
        assertEquals(q["redirect_uri"], f["redirect_uri"]); assertEquals("4/a+b", f["code"]); assertFalse("client_secret" in f)
        val shown = page.get(3, TimeUnit.SECONDS)
        assertEquals(200, shown.code); assertTrue("You can close this window" in shown.body); assertFalse("4/a" in shown.body)
        assertEquals("refresh-1", secure.get("google.refresh"))
        assertEquals("access-1", g.accessToken(false)); assertEquals(1, posts.size)   // cached
    }

    @Test fun wrongStateIsIgnored() = runBlocking {
        val bad = CompletableFuture<Int>()
        val g = google(browser = browser { q ->
            bad.complete(get("${q["redirect_uri"]}/?state=wrong&code=evil").code); get("${q["redirect_uri"]}/?state=wrong&error=access_denied"); approve(q) })
        assertEquals("access-1", g.accessToken(true))
        assertEquals(404, bad.get(3, TimeUnit.SECONDS)); assertEquals("code-1", posts.single().second["code"])
    }

    @Test fun denialReturnsNull() = runBlocking {
        val g = google(browser = browser { q -> get("${q["redirect_uri"]}/?error=access_denied&state=${enc(q.getValue("state"))}") })
        assertNull(g.accessToken(true)); assertTrue(posts.isEmpty())
    }

    @Test fun otherBrowserErrorsAreReported() {
        val g = google(browser = browser { q -> get("${q["redirect_uri"]}/?error=org_internal&state=${enc(q.getValue("state"))}") })
        assertTrue("org_internal" in authError { g.accessToken(true) }.message!!)
    }

    @Test fun strayAndSilentConnectionsDontBlock() = runBlocking {
        val g = google(browser = browser { q ->
            val port = URI(q.getValue("redirect_uri")).port
            val silent = List(3) { Socket("127.0.0.1", port) }
            get("${q["redirect_uri"]}/favicon.ico"); approve(q); silent.forEach { it.close() } })
        withTimeout(4000) { assertEquals("access-1", g.accessToken(true)) }
    }

    @Test fun refreshesWithoutBrowser() = runBlocking {
        secure.put("google.refresh", "saved"); reply = { tokens("access-2") }
        val g = google(secret = "shh")
        assertEquals("access-2", g.accessToken(false))
        posts.single().second.let { assertEquals("refresh_token", it["grant_type"]); assertEquals("saved", it["refresh_token"]); assertEquals("shh", it["client_secret"]) }
        assertEquals("saved", secure.get("google.refresh"))
        now += 3600_000; reply = { tokens("access-3") }
        assertEquals("access-3", g.accessToken(true))   // expired, so refreshed again; still no browser
    }

    @Test fun invalidGrantForgetsTheToken() = runBlocking {
        secure.put("google.refresh", "old"); reply = { Http.Resp(400, """{"error":"invalid_grant"}""") }
        val g = google()
        assertNull(g.accessToken(false)); assertNull(secure.get("google.refresh"))
        assertNull(g.accessToken(false)); assertEquals(1, posts.size)
    }

    @Test fun beingOfflineKeepsTheToken() {
        secure.put("google.refresh", "saved"); reply = { throw java.io.IOException("offline") }
        val g = google()
        runBlocking { assertNull(g.accessToken(false)) }
        assertTrue("internet" in authError { g.accessToken(true) }.message!!)
        assertEquals("saved", secure.get("google.refresh"))
    }

    @Test fun missingDriveScopeIsExplained() {
        reply = { tokens("access-1", "refresh-1", scope = "openid email") }
        val g = google(browser = browser { approve(it) })
        assertTrue("Drive" in authError { g.accessToken(true) }.message!!)
        assertNull(secure.get("google.refresh")); runBlocking { assertNull(g.accessToken(false)) }
    }

    @Test fun unavailableWithoutClientId() = runBlocking {
        val g = google(id = " ")
        assertFalse(g.available); assertTrue(google().available); assertNull(g.accessToken(false)); assertTrue(posts.isEmpty())
    }

    @Test fun givesUpAfterTheLimit() = runBlocking { assertNull(google(limit = 200, browser = {}).accessToken(true)) }

    @Test fun secondAttemptReplacesTheFirst() = runBlocking {
        val asked = CopyOnWriteArrayList<Map<String, String>>()
        val g = google(browser = { url -> asked += query(url); if (asked.size == 2) thread(isDaemon = true) { approve(asked[1]) } })
        val first = async(Dispatchers.IO) { g.accessToken(true) }
        withTimeout(3000) { while (asked.isEmpty()) delay(10) }
        assertEquals("access-1", g.accessToken(true)); assertNull(first.await())
    }

    @Test fun cancellingClosesThePort() = runBlocking {
        val asked = CompletableFuture<Map<String, String>>()
        val g = google(browser = { asked.complete(query(it)) })
        val job = async(Dispatchers.IO) { g.accessToken(true) }
        val port = URI(asked.get(3, TimeUnit.SECONDS).getValue("redirect_uri")).port
        withTimeout(2000) { job.cancelAndJoin() }
        assertTrue(runCatching { Socket("127.0.0.1", port).close() }.isFailure)
    }

    @Test fun signOutForgetsWithoutTellingGoogle() = runBlocking {
        secure.put("google.refresh", "saved")
        val g = google(); assertNotNull(g.accessToken(false)); posts.clear()
        g.signOut()
        assertNull(secure.get("google.refresh")); assertNull(g.accessToken(false))
        assertTrue(posts.isEmpty())   // revoking would disconnect the person's phone too
    }
}
