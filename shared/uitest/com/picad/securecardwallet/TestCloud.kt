package com.picad.securecardwallet

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLConnection
import java.net.URLDecoder
import java.net.URLStreamHandler
import java.util.Base64
import java.util.UUID

/** One https request the app made during a test. */
class CloudRequest(val method: String, val url: String, val headers: Map<String, String>, val body: String)

/**
 * Answers every https request the app makes during a test, so that no test can reach the live service. The app's code
 * isn't changed for it: Java asks this for each https address.
 */
object TestCloud {
    @Volatile var answer: (CloudRequest) -> Http.Resp = { throw IOException("No test cloud is set up.") }
    /** The last few requests, to explain a failed test. */
    val recent = java.util.concurrent.ConcurrentLinkedDeque<String>()
    private var installed = false

    @Synchronized fun install() {
        if (installed) return
        URL.setURLStreamHandlerFactory { if (it == "https") Handler else null }
        installed = true
    }

    private object Handler : URLStreamHandler() {
        override fun openConnection(u: URL): URLConnection = Connection(u)
        override fun getDefaultPort() = 443
    }

    private class Connection(u: URL) : HttpURLConnection(u) {
        private val sent = ByteArrayOutputStream()
        private val headers = mutableMapOf<String, String>()
        private val resp by lazy { recent.add("${headers["X-HTTP-Method-Override"] ?: method} ${url.path.substringAfter("/documents")}"); if (recent.size > 8) recent.poll(); answer(CloudRequest(headers["X-HTTP-Method-Override"] ?: method, url.toString(), headers, sent.toString("UTF-8"))) }
        override fun setRequestProperty(key: String, value: String) { headers[key] = value }
        override fun connect() {}
        override fun disconnect() {}
        override fun usingProxy() = false
        override fun getOutputStream() = sent
        override fun getResponseCode() = resp.code
        override fun getInputStream(): InputStream = if (resp.code >= 400) throw IOException("HTTP ${resp.code}") else ByteArrayInputStream(resp.body.toByteArray())
        override fun getErrorStream(): InputStream = ByteArrayInputStream(resp.body.toByteArray())
    }
}

/**
 * A small stand-in for the parts of Firebase the app uses, kept in memory. It is for testing the screens. The server's
 * real rules are tested on Google's emulator (firebase/rules_test.py and the two-device test).
 */
class FakeFirebase {
    class Account(val uid: String, var email: String, var password: String, var confirmed: Boolean = false, var signedInAt: Long = now())

    @Volatile var offline = false
    /** What switches.json says. */
    @Volatile var switches = """{"sync": true, "sharing": true}"""
    val accounts = mutableListOf<Account>()
    val docs = sortedMapOf<String, JSONObject>()
    val requests = mutableListOf<CloudRequest>()

    fun use(): FakeFirebase { TestCloud.install(); TestCloud.answer = ::answer; return this }
    fun account(email: String) = synchronized(this) { accounts.firstOrNull { it.email == email } }

    @Synchronized private fun answer(r: CloudRequest): Http.Resp {
        if (offline) throw IOException("offline")
        requests += r
        val url = r.url
        return when {
            url.endsWith("/switches.json") -> Http.Resp(200, switches)
            "identitytoolkit" in url -> auth(url.substringAfter("accounts:").substringBefore("?"), JSONObject(r.body))
            "securetoken" in url -> refresh(r.body)
            "firestore" in url -> firestore(r)
            else -> Http.Resp(404, "{}")
        }
    }

    // ---- accounts

    private fun token(a: Account): String {
        val part = { o: JSONObject -> Base64.getUrlEncoder().withoutPadding().encodeToString(o.toString().toByteArray()) }
        return part(JSONObject().put("alg", "none")) + "." + part(JSONObject().put("sub", a.uid).put("email", a.email)
            .put("email_verified", a.confirmed).put("iat", now()).put("auth_time", a.signedInAt)) + ".x"
    }
    private fun byToken(t: String) = runCatching {
        JSONObject(Base64.getUrlDecoder().decode(t.split(".")[1]).decodeToString()).getString("sub") }.getOrNull()?.let { uid -> accounts.firstOrNull { it.uid == uid } }
    private fun session(a: Account) = ok(JSONObject().put("localId", a.uid).put("email", a.email).put("idToken", token(a)).put("refreshToken", "refresh-${a.uid}"))
    private fun ok(o: JSONObject = JSONObject()) = Http.Resp(200, o.toString())
    private fun error(code: Int, message: String) = Http.Resp(code, JSONObject().put("error", JSONObject().put("message", message)).toString())

    private fun auth(what: String, b: JSONObject): Http.Resp {
        val me = byToken(b.optString("idToken"))
        return when (what) {
            "signUp" -> if (accounts.any { it.email == b.getString("email") }) error(400, "EMAIL_EXISTS")
                else session(Account("uid" + UUID.randomUUID().toString().take(8), b.getString("email"), b.getString("password")).also { accounts += it })
            "signInWithPassword" -> accounts.firstOrNull { it.email == b.getString("email") && it.password == b.getString("password") }
                ?.let { it.signedInAt = now(); session(it) } ?: error(400, "INVALID_LOGIN_CREDENTIALS")
            "lookup" -> if (me == null) error(400, "INVALID_ID_TOKEN") else ok(JSONObject().put("users", JSONArray().put(JSONObject().put("email", me.email)
                .put("passwordHash", "x").put("providerUserInfo", JSONArray().put(JSONObject().put("providerId", "password"))))))
            "update" -> if (me == null) error(400, "INVALID_ID_TOKEN") else { if (b.has("password")) me.password = b.getString("password"); session(me) }
            "sendOobCode" -> ok()
            "delete" -> if (me == null) error(400, "INVALID_ID_TOKEN") else { accounts -= me; ok() }
            else -> error(400, "OPERATION_NOT_ALLOWED")
        }
    }
    private fun refresh(body: String) = accounts.firstOrNull { "refresh_token=refresh-${it.uid}" in body }
        ?.let { ok(JSONObject().put("id_token", token(it)).put("refresh_token", "refresh-${it.uid}")) } ?: error(400, "TOKEN_EXPIRED")

    // ---- documents

    private fun firestore(r: CloudRequest): Http.Resp {
        val me = byToken(r.headers["Authorization"].orEmpty().removePrefix("Bearer "))?.uid ?: return error(401, "UNAUTHENTICATED")
        val path = URLDecoder.decode(r.url.substringAfter("/documents").substringBefore("?"), "UTF-8").trimStart('/')
        if (path == ":runQuery") {
            val q = JSONObject(r.body).getJSONObject("structuredQuery")
            val from = q.getJSONArray("from").getJSONObject(0).getString("collectionId"); val f = q.getJSONObject("where").getJSONObject("fieldFilter")
            val field = f.getJSONObject("field").getString("fieldPath"); val want = f.getJSONObject("value").getString("stringValue")
            val found = JSONArray()
            docs.filter { (p, d) -> p.startsWith("$from/") && Firestore.str(d, field) == want }.forEach { (p, d) -> found.put(JSONObject().put("document", document(p, d))) }
            return Http.Resp(200, found.toString())
        }
        // Everyone's own vault and keys. The full rules are tested elsewhere.
        val owner = path.split("/").let { if (it[0] == "vaults" || it[0] == "keys") it[1] else me }
        if (owner != me) return error(403, "PERMISSION_DENIED")
        return when (r.method) {
            "GET" -> when {
                path.count { it == '/' } % 2 == 1 -> docs[path]?.let { ok(document(path, it)) } ?: error(404, "NOT_FOUND")
                else -> ok(JSONObject().put("documents", JSONArray().apply { docs.filterKeys { it.startsWith("$path/") }.forEach { (p, d) -> put(document(p, d)) } }))
            }
            "PATCH" -> { docs[path] = JSONObject(r.body).getJSONObject("fields"); ok() }
            "POST" -> { docs["$path/" + UUID.randomUUID()] = JSONObject(r.body).getJSONObject("fields"); ok() }
            "DELETE" -> { docs.remove(path); ok() }
            else -> error(405, r.method)
        }
    }
    private fun document(path: String, fields: JSONObject) = JSONObject().put("name", "projects/test/databases/(default)/documents/$path").put("fields", fields)

    companion object { private fun now() = System.currentTimeMillis() / 1000 }
}
