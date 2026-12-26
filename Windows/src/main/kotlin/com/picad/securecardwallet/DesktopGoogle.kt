package com.picad.securecardwallet

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.atomic.AtomicReference

data class GoogleEndpoints(
    val auth: String = "https://accounts.google.com/o/oauth2/v2/auth",
    val token: String = "https://oauth2.googleapis.com/token",
)

private fun formEncode(fields: Map<String, String>) = fields.entries.joinToString("&") { (k, v) -> "$k=${URLEncoder.encode(v, "UTF-8")}" }
private fun postForm(url: String, fields: Map<String, String>) =
    Http.call("POST", url, formEncode(fields).toByteArray(), mapOf("Content-Type" to "application/x-www-form-urlencoded"))

/** Google sign-in for desktop apps: the person's own browser, with the answer sent back to a port on this computer (PKCE). */
class DesktopGoogle(
    private val clientId: String, private val clientSecret: String, private val secure: SecurePrefs, private val openBrowser: (String) -> Unit,
    private val endpoints: GoogleEndpoints = GoogleEndpoints(),
    private val post: (url: String, fields: Map<String, String>) -> Http.Resp = ::postForm,
    private val clock: () -> Long = System::currentTimeMillis,
    private val waitLimitMs: Long = 5 * 60_000L,
) : GoogleAuthorizer {
    private class Access(val token: String, val expires: Long)
    private var access: Access? = null
    private var signOuts = 0   // lets a request that was under way during a sign-out notice, and drop its tokens
    private val refreshing = Mutex()
    private val waiting = AtomicReference<CompletableDeferred<Map<String, String>?>?>(null)

    /** True while the person is in the browser, so the app shouldn't lock and drop the sign-in. */
    val waitingForBrowser get() = waiting.get() != null
    override val available get() = clientId.isNotBlank()

    override suspend fun accessToken(interactive: Boolean): String? {
        if (!available) { if (interactive) throw AuthException("Google sign-in isn't set up in this copy of the app. Continue with email."); return null }
        return withContext(Dispatchers.IO) { refreshing.withLock { cached() ?: refresh(interactive) } ?: if (interactive) signIn() else null }
    }

    override fun signOut() {
        // Not revoked at Google: that would also disconnect the app on the person's phone.
        synchronized(this) { signOuts++; access = null; secure.put(REFRESH, null) }
        waiting.getAndSet(null)?.complete(null)
    }

    @Synchronized private fun cached() = access?.takeIf { clock() < it.expires }?.token
    @Synchronized private fun signOutCount() = signOuts

    /** Keeps the tokens unless the person signed out in the meantime. */
    @Synchronized private fun keep(j: JSONObject, refresh: String?, startedAt: Int): String? {
        if (signOuts != startedAt) return null
        val token = j.getString("access_token")
        access = Access(token, clock() + (j.optLong("expires_in", 0) - 60) * 1000)
        // If it can't be stored, sign-in still works until the app closes.
        runCatching { secure.put(REFRESH, refresh) }
        return token
    }

    private fun refresh(interactive: Boolean): String? {
        val started = signOutCount(); val saved = secure.get(REFRESH) ?: return null
        val r = try { post(endpoints.token, client() + mapOf("grant_type" to "refresh_token", "refresh_token" to saved)) }
            catch (e: Exception) { if (interactive) throw offline(); return null }
        val j = json(r)
        if (r.code < 400 && j.optString("access_token").isNotEmpty() && hasDrive(j)) return keep(j, j.optString("refresh_token").ifBlank { saved }, started)
        if (r.code < 400 || j.optString("error") == "invalid_grant") synchronized(this) { if (signOuts == started) { access = null; secure.put(REFRESH, null) } }
        return null
    }

    private suspend fun signIn(): String? {
        val started = signOutCount(); val verifier = random(); val state = random()
        val answer = CompletableDeferred<Map<String, String>?>()
        waiting.getAndSet(answer)?.complete(null)   // only the newest attempt counts
        val server = try { ServerSocket(0, 50, InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1))) }
            catch (e: Exception) { throw AuthException("Couldn't start Google sign-in on this computer. Try again, or continue with email.") }
        val redirect = "http://127.0.0.1:${server.localPort}"
        val url = endpoints.auth + "?" + formEncode(mapOf("client_id" to clientId, "redirect_uri" to redirect, "response_type" to "code",
            "scope" to "$DRIVE_SCOPE email profile openid", "state" to state, "prompt" to "select_account",
            "code_challenge" to base64(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())), "code_challenge_method" to "S256"))
        val back = try { server.use { withTimeoutOrNull(waitLimitMs) { waitForBrowser(it, state, answer, url) } } }
            finally { waiting.compareAndSet(answer, null) } ?: return null
        back["error"]?.let { if (it == "access_denied") return null; throw failed(it) }

        val r = try { post(endpoints.token, client() + mapOf("grant_type" to "authorization_code", "code" to back.getValue("code"), "code_verifier" to verifier, "redirect_uri" to redirect)) }
            catch (e: Exception) { throw offline() }
        val j = json(r)
        if (r.code >= 400 || j.optString("access_token").isEmpty()) throw failed(j.optString("error"))
        if (!hasDrive(j)) throw AuthException("Backup needs access to the app's own folder in your Google Drive. Try again and tick the Google Drive box.")
        return keep(j, j.optString("refresh_token").ifBlank { null }, started)
    }

    /** Opens the browser and waits for Google's answer. Null when a newer attempt or a sign-out replaced this one. */
    private suspend fun waitForBrowser(server: ServerSocket, state: String, answer: CompletableDeferred<Map<String, String>?>, url: String) = coroutineScope {
        val open = ConcurrentLinkedQueue<Socket>()
        // Browsers open spare connections and send nothing on them, so each connection gets its own coroutine.
        val loop = launch(Dispatchers.IO) {
            while (true) {
                val s = try { server.accept() } catch (e: Exception) { answer.completeExceptionally(failed("")); break }
                open += s
                if (open.size > MAX_CONNECTIONS) open.poll()?.let { runCatching { it.close() } }
                if (server.isClosed) { runCatching { s.close() }; break }
                launch { try { serve(s, state)?.let { answer.complete(it) } } catch (e: Exception) { } finally { open -= s; runCatching { s.close() } } }
            }
        }
        try {
            try { openBrowser(url) } catch (e: Exception) { throw AuthException("Couldn't open your browser. Check that one is installed, or continue with email.") }
            answer.await()
        } finally { runCatching { server.close() }; loop.cancel(); open.forEach { runCatching { it.close() } } }   // closing is what ends blocked reads
    }

    /** Answers one request. Returns its values only if it is Google's reply to this sign-in. */
    private fun serve(s: Socket, state: String): Map<String, String>? {
        s.soTimeout = 10_000
        val line = (readHead(s.getInputStream()) ?: return null).substringBefore("\r\n").split(' ')
        val target = line.getOrElse(1) { "" }
        val q = if (line[0] == "GET" && target.startsWith("/?")) runCatching { parseQuery(target.drop(2)) }.getOrDefault(emptyMap()) else emptyMap()
        val ours = MessageDigest.isEqual(q["state"].orEmpty().toByteArray(), state.toByteArray()) && ("code" in q || "error" in q)
        val body = (if (ours) DONE_PAGE else "Not found").toByteArray()
        val head = "HTTP/1.1 ${if (ours) "200 OK" else "404 Not Found"}\r\nContent-Type: ${if (ours) "text/html" else "text/plain"}; charset=utf-8\r\nContent-Length: ${body.size}\r\n" +
            "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; img-src data:\r\nConnection: close\r\n\r\n"
        runCatching { s.getOutputStream().apply { write(head.toByteArray() + body); flush() } }   // the answer counts even if the page can't be shown
        return q.takeIf { ours }
    }

    private fun readHead(input: InputStream): String? {
        val buf = ByteArray(16 * 1024); var n = 0
        while (n < buf.size) {
            val got = input.read(buf, n, buf.size - n); if (got < 0) return null
            n += got
            val text = String(buf, 0, n, Charsets.ISO_8859_1)
            if ("\r\n\r\n" in text) return text
        }
        return null
    }

    private fun parseQuery(q: String) = q.split('&').filter { it.isNotEmpty() }
        .associate { URLDecoder.decode(it.substringBefore('='), "UTF-8") to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8") }
    private fun client() = mapOf("client_id" to clientId) + if (clientSecret.isBlank()) emptyMap() else mapOf("client_secret" to clientSecret)
    private fun json(r: Http.Resp) = runCatching { JSONObject(r.body) }.getOrDefault(JSONObject())
    private fun hasDrive(j: JSONObject) = j.optString("scope").let { it.isBlank() || DRIVE_SCOPE in it.split(' ') }
    private fun base64(b: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(b)
    private fun random() = base64(ByteArray(32).also { SecureRandom().nextBytes(it) })
    private fun offline() = AuthException(GoogleAuthErrors.message(GoogleAuthErrors.NETWORK_ERROR))
    private fun failed(error: String) = AuthException(
        if (Regex("[a-z_]{1,40}").matches(error)) "Google sign-in failed ($error). Try again, or continue with email." else GoogleAuthErrors.message(null))

    private companion object {
        const val REFRESH = "google.refresh"
        const val MAX_CONNECTIONS = 16
        const val DONE_PAGE = "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Secure Card Wallet</title><link rel=\"icon\" href=\"data:,\">" +
            "<style>body{font:18px system-ui,sans-serif;text-align:center;margin-top:20vh;color:#222;background:#fff}</style></head>" +
            "<body><h1>You can close this window</h1><p>Go back to Secure Card Wallet to continue.</p></body></html>"
    }
}
