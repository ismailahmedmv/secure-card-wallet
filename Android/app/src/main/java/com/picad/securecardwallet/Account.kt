package com.picad.securecardwallet

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Base64

const val FIREBASE_API_KEY = "AIzaSyA-0EHDIAMe-uF0coZ7SvsBBigyfrZF1EE"
const val DRIVE_SCOPE = "https://www.googleapis.com/auth/drive.appdata"

/** [code] is Firebase's error code (e.g. CREDENTIAL_TOO_OLD_LOGIN_AGAIN) when there is one. */
class AuthException(msg: String, val code: String = "") : Exception(msg)

object Http {
    data class Resp(val code: Int, val body: String)
    fun call(method: String, url: String, body: ByteArray? = null, headers: Map<String, String> = emptyMap()): Resp {
        val c = URL(url).openConnection() as HttpURLConnection
        c.requestMethod = if (method == "PATCH") "POST" else method
        if (method == "PATCH") c.setRequestProperty("X-HTTP-Method-Override", "PATCH")
        c.connectTimeout = 20000; c.readTimeout = 30000
        headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
        if (body != null) { c.doOutput = true; c.outputStream.use { it.write(body) } }
        val code = c.responseCode
        val text = (if (code < 400) c.inputStream else c.errorStream)?.use { it.readBytes().decodeToString() } ?: ""
        return Resp(code, text)
    }
}

object FirebaseAuthRest {
    private const val BASE = "https://identitytoolkit.googleapis.com/v1/accounts:"
    fun friendly(code: String): String = when {
        code.startsWith("EMAIL_EXISTS") -> "An account with this email already exists. Sign in instead."
        code.startsWith("EMAIL_NOT_FOUND") || code.startsWith("INVALID_PASSWORD") || code.startsWith("INVALID_LOGIN_CREDENTIALS") -> "Email or password is incorrect."
        code.startsWith("USER_DISABLED") -> "This account has been disabled."
        code.startsWith("TOO_MANY_ATTEMPTS") -> "Too many attempts. Try again later."
        code.startsWith("WEAK_PASSWORD") -> "Choose a stronger password."
        code.startsWith("INVALID_EMAIL") -> "Enter a valid email address."
        code.startsWith("NEED_CONFIRMATION") -> "This email already has an account with another sign-in method. Sign in that way, then add this method in Settings → Sign-in methods."
        code.startsWith("FEDERATED_USER_ID_ALREADY_LINKED") || code.startsWith("CREDENTIAL_TOO_OLD") && false -> "That account is already connected to a different wallet."
        code.startsWith("PROVIDER_ALREADY_LINKED") -> "This sign-in method is already connected."
        code.startsWith("CREDENTIAL_TOO_OLD") || code.startsWith("TOKEN_EXPIRED") -> "For your security, confirm it's you and try again."
        code.startsWith("INVALID_IDP_RESPONSE") -> "Google didn't accept this sign-in. Try again, or continue with email."
        code.startsWith("OPERATION_NOT_ALLOWED") -> "This sign-in method is turned off. Continue with email instead."
        code.startsWith("INVALID_ID_TOKEN") || code.startsWith("USER_NOT_FOUND") -> "Your session has ended. Sign in again."
        else -> "Something went wrong ($code)."
    }
    suspend fun post(endpoint: String, body: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        val r = try { Http.call("POST", "$BASE$endpoint?key=$FIREBASE_API_KEY", body.toString().toByteArray(), mapOf("Content-Type" to "application/json")) }
        catch (e: Exception) { throw AuthException("No connection. Check your internet and try again.") }
        val j = runCatching { JSONObject(r.body) }.getOrDefault(JSONObject())
        if (r.code >= 400) { val code = j.optJSONObject("error")?.optString("message") ?: "HTTP ${r.code}"; throw AuthException(friendly(code), code) }
        j
    }
    private fun session(j: JSONObject, provider: String): Session {
        if (j.optBoolean("needConfirmation")) throw AuthException(friendly("NEED_CONFIRMATION"))
        if (!j.has("idToken")) throw AuthException(friendly("NO_TOKEN"))
        return Session(j.getString("localId"), j.optString("email"), provider, j.getString("idToken"), j.getString("refreshToken"), System.currentTimeMillis())
    }
    suspend fun linkGoogle(idToken: String, accessToken: String) = session(post("signInWithIdp", JSONObject().put("idToken", idToken)
        .put("postBody", "access_token=${URLEncoder.encode(accessToken, "UTF-8")}&providerId=google.com")
        .put("requestUri", "http://localhost").put("returnSecureToken", true).put("returnIdpCredential", true)), "Google")
    suspend fun linkPassword(idToken: String, email: String, pw: String) = session(post("update", JSONObject().put("idToken", idToken).put("email", email).put("password", pw).put("returnSecureToken", true)), "Email")
    suspend fun unlink(idToken: String, provider: String) { post("update", JSONObject().put("idToken", idToken).put("deleteProvider", org.json.JSONArray().put(provider))) }
    /** (email, provider ids e.g. password, google.com, apple.com) */
    suspend fun lookup(idToken: String): Pair<String, List<String>> {
        val u = post("lookup", JSONObject().put("idToken", idToken)).optJSONArray("users")?.optJSONObject(0) ?: return "" to emptyList()
        val arr = u.optJSONArray("providerUserInfo"); val ids = (0 until (arr?.length() ?: 0)).map { arr!!.getJSONObject(it).optString("providerId") }.toMutableList()
        if (u.has("passwordHash") && "password" !in ids) ids += "password"
        return u.optString("email") to ids
    }
    suspend fun signUp(email: String, pw: String) = session(post("signUp", JSONObject().put("email", email).put("password", pw).put("returnSecureToken", true)), "Email")
    suspend fun signIn(email: String, pw: String) = session(post("signInWithPassword", JSONObject().put("email", email).put("password", pw).put("returnSecureToken", true)), "Email")
    suspend fun signInGoogle(accessToken: String) = session(post("signInWithIdp", JSONObject()
        .put("postBody", "access_token=${URLEncoder.encode(accessToken, "UTF-8")}&providerId=google.com")
        .put("requestUri", "http://localhost").put("returnSecureToken", true).put("returnIdpCredential", true)), "Google")
    suspend fun resetPassword(email: String) { post("sendOobCode", JSONObject().put("requestType", "PASSWORD_RESET").put("email", email)) }
    /** Emails a link that confirms the address belongs to this person. */
    suspend fun sendConfirmation(idToken: String) { post("sendOobCode", JSONObject().put("requestType", "VERIFY_EMAIL").put("idToken", idToken)) }
    suspend fun delete(idToken: String) { post("delete", JSONObject().put("idToken", idToken)) }
    suspend fun refresh(refresh: String): Pair<String, String> = withContext(Dispatchers.IO) {
        val r = Http.call("POST", "https://securetoken.googleapis.com/v1/token?key=$FIREBASE_API_KEY",
            "grant_type=refresh_token&refresh_token=$refresh".toByteArray(), mapOf("Content-Type" to "application/x-www-form-urlencoded"))
        if (r.code >= 400) throw AuthException("Session expired. Please sign in again.", "TOKEN_EXPIRED")
        val j = JSONObject(r.body); j.getString("id_token") to j.getString("refresh_token")
    }
}

data class Session(val uid: String, val email: String, val provider: String, val idToken: String, val refreshToken: String, val issued: Long = 0) {
    fun toJson() = JSONObject().put("uid", uid).put("email", email).put("provider", provider).put("idToken", idToken).put("refreshToken", refreshToken).put("issued", issued).toString()
    companion object {
        fun fromJson(s: String) = runCatching { JSONObject(s).let { Session(it.getString("uid"), it.optString("email"), it.optString("provider"), it.optString("idToken"), it.optString("refreshToken"), it.optLong("issued")) } }.getOrNull()
    }
}

object IdToken {
    /** Whether the token says its email is confirmed. Only used to guide the person; the server's rules decide. */
    fun emailConfirmed(token: String): Boolean = runCatching {
        JSONObject(Base64.getUrlDecoder().decode(token.split(".")[1]).decodeToString()).optBoolean("email_verified")
    }.getOrDefault(false)
}

object Validation {
    fun email(s: String) = Regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$").matches(s.trim())
    fun password(s: String) = s.length >= 8 && s.any { it.isLetter() } && s.any { it.isDigit() }
}

/** Stores secrets in SharedPreferences sealed with the Android Keystore key. */
class SecurePrefs(private val prefs: SharedPreferences, private val sealer: Sealer?) {
    fun put(key: String, value: String?) {
        if (value == null) { prefs.edit().remove(key).apply(); return }
        val data = sealer?.seal(value.encodeToByteArray()) ?: value.encodeToByteArray()
        prefs.edit().putString(key, Base64.getEncoder().encodeToString(data)).apply()
    }
    fun get(key: String): String? {
        val b = prefs.getString(key, null) ?: return null
        return runCatching { val d = Base64.getDecoder().decode(b); (sealer?.open(d) ?: d).decodeToString() }.getOrNull()
    }
}

class AccountStore(private val prefs: SharedPreferences, private val secure: SecurePrefs) {
    var session by mutableStateOf(secure.get("auth.session")?.let { Session.fromJson(it) }); private set
    var recoveryCode by mutableStateOf(secure.get("recovery.code")); private set
    var recoveryConfirmed by mutableStateOf(prefs.getBoolean("recovery.confirmed", false)); private set
    val signedIn get() = session != null
    val recoveryReady get() = recoveryCode != null && recoveryConfirmed

    fun saveSession(s: Session) { session = s; secure.put("auth.session", s.toJson()) }
    fun storeRecoveryCode(code: String, confirmed: Boolean) {
        recoveryCode = code; recoveryConfirmed = confirmed
        secure.put("recovery.code", code); prefs.edit().putBoolean("recovery.confirmed", confirmed).apply()
    }
    /** `renew` asks for a new token even if this one is still valid, to pick up a just-confirmed email. */
    suspend fun freshToken(renew: Boolean = false): String? {
        val s = session ?: return null
        if (!renew && System.currentTimeMillis() - s.issued < 45 * 60_000L) return s.idToken
        return runCatching { val (id, rt) = FirebaseAuthRest.refresh(s.refreshToken); saveSession(s.copy(idToken = id, refreshToken = rt, issued = System.currentTimeMillis())); id }.getOrNull()
    }
    /** Sends the confirmation link; returns what to tell the person. */
    suspend fun sendConfirmation(): String = try {
        FirebaseAuthRest.sendConfirmation(freshToken() ?: throw AuthException("Session expired. Please sign in again."))
        "Link sent to ${session?.email}. Open it, then come back and tap \"I've confirmed\"."
    } catch (e: Exception) { e.message ?: "Couldn't send the link." }
    var providers by mutableStateOf(listOf<String>()); private set
    var linkMessage by mutableStateOf<String?>(null)
    var busy by mutableStateOf(false); private set
    suspend fun refreshProviders() {
        val t = freshToken() ?: return
        runCatching { FirebaseAuthRest.lookup(t) }.getOrNull()?.let { (email, ids) -> providers = ids
            session?.let { s -> if (s.email.isBlank() && email.isNotBlank()) saveSession(s.copy(email = email)) } }
    }
    private suspend fun linking(name: String, work: suspend (String) -> Session): String? {
        busy = true; linkMessage = null
        return try {
            val t = freshToken() ?: throw AuthException("Session expired. Please sign in again.")
            val n = work(t); val old = session
            saveSession(if (old != null && n.uid == old.uid) n.copy(provider = old.provider, email = n.email.ifBlank { old.email }) else n)
            refreshProviders(); linkMessage = "$name connected. You can now sign in with it on any device."; null
        } catch (e: Exception) { linkMessage = e.message; e.message } finally { busy = false }
    }
    suspend fun linkGoogle(google: GoogleAuthorizer) { linking("Google") { t ->
        val access = google.accessToken(true) ?: throw AuthException("Google sign-in was cancelled."); FirebaseAuthRest.linkGoogle(t, access) } }
    suspend fun linkPassword(email: String, pw: String): String? = linking("Email & password") { t -> FirebaseAuthRest.linkPassword(t, email, pw) }
    suspend fun unlink(provider: String) {
        if (providers.size < 2) return
        busy = true
        try { FirebaseAuthRest.unlink(freshToken() ?: return, provider); refreshProviders(); linkMessage = null }
        catch (e: Exception) { linkMessage = e.message } finally { busy = false }
    }
    fun signOut() {
        session = null; recoveryCode = null; recoveryConfirmed = false
        secure.put("auth.session", null); secure.put("recovery.code", null)
        prefs.edit().remove("recovery.confirmed").remove("drive.on").apply()
    }

    /**
     * Deletes the Firebase account only, and signs out. Throws [AuthException] and changes nothing if Firebase refuses
     * (for example CREDENTIAL_TOO_OLD_LOGIN_AGAIN when the last sign-in is over about 5 minutes old).
     * Returns a token that stays valid for about an hour, so the caller can still remove the account's data.
     */
    suspend fun deleteAuthAccount(): AccountDeletion.Deleted {
        val s = session ?: throw AuthException("Sign in again to delete your account.", "NO_SESSION")
        val (id, rt) = FirebaseAuthRest.refresh(s.refreshToken)
        saveSession(s.copy(idToken = id, refreshToken = rt, issued = System.currentTimeMillis()))
        FirebaseAuthRest.delete(id)
        signOut()
        return AccountDeletion.Deleted(s.uid, s.email, id)
    }

    /** Confirms the signed-in person again. Only the same account is accepted; returns an error message or null. */
    private suspend fun reauthenticate(work: suspend () -> Session): String? {
        val old = session ?: return "Sign in again to delete your account."
        busy = true
        return try {
            val n = work()
            if (n.uid != old.uid) "That's a different account. Confirm with the sign-in you use for ${old.email.ifBlank { "this wallet" }}."
            else { saveSession(n.copy(provider = old.provider, email = n.email.ifBlank { old.email })); null }
        } catch (e: Exception) { e.message ?: "Couldn't confirm it's you." } finally { busy = false }
    }
    suspend fun reauthenticatePassword(pw: String): String? = reauthenticate { FirebaseAuthRest.signIn(session?.email ?: "", pw) }
    suspend fun reauthenticateGoogle(google: GoogleAuthorizer): String? = reauthenticate {
        val access = google.accessToken(true) ?: throw AuthException("Google sign-in was cancelled."); FirebaseAuthRest.signInGoogle(access) }
}

/** Order of an account deletion: the Firebase account first, then its data. A refusal leaves everything untouched. */
object AccountDeletion {
    data class Deleted(val uid: String, val email: String, val token: String)
    sealed class Outcome { object Done : Outcome(); object NeedsReauth : Outcome(); data class Failed(val message: String) : Outcome() }
    private val reauthCodes = listOf("CREDENTIAL_TOO_OLD_LOGIN_AGAIN", "TOKEN_EXPIRED", "USER_TOKEN_EXPIRED", "INVALID_ID_TOKEN")
    fun needsReauth(code: String) = reauthCodes.any { code.startsWith(it) }

    suspend fun run(deleteAuth: suspend () -> Deleted, removeData: suspend (Deleted) -> Unit, wipeLocal: () -> Unit): Outcome {
        val gone = try { deleteAuth() }
            catch (e: AuthException) { return if (needsReauth(e.code)) Outcome.NeedsReauth else Outcome.Failed(e.message ?: "Couldn't delete your account.") }
            catch (e: Exception) { return Outcome.Failed(e.message ?: "Couldn't delete your account.") }
        runCatching { removeData(gone) }   // the account is gone either way; best effort for its data
        wipeLocal()
        return Outcome.Done
    }
}

/** Launcher icon variants backed by activity-aliases in the manifest. */
data class IconOption(val id: String, val name: String, val mipmap: Int)
object AppIcons {
    val all = listOf(
        IconOption("Midnight", "Midnight", R.drawable.icon_preview_midnight), IconOption("Ocean", "Ocean", R.drawable.icon_preview_ocean),
        IconOption("Emerald", "Emerald", R.drawable.icon_preview_emerald), IconOption("Sunset", "Sunset", R.drawable.icon_preview_sunset),
        IconOption("Rose", "Rose", R.drawable.icon_preview_rose), IconOption("Graphite", "Graphite", R.drawable.icon_preview_graphite),
        IconOption("Aurora", "Aurora", R.drawable.icon_preview_aurora), IconOption("Gold", "Gold", R.drawable.icon_preview_gold),
    )
    fun current(ctx: Context) = ctx.getSharedPreferences("scw", Context.MODE_PRIVATE).getString("icon", "Midnight")!!
    fun set(ctx: Context, id: String) {
        val pm = ctx.packageManager
        all.forEach { o ->
            pm.setComponentEnabledSetting(ComponentName(ctx, "${ctx.packageName}.Icon${o.id}"),
                if (o.id == id) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP)
        }
        ctx.getSharedPreferences("scw", Context.MODE_PRIVATE).edit().putString("icon", id).apply()
    }
}

/** Bridge for Google authorization (needs an Activity to show the consent screen). */
interface GoogleAuthorizer { suspend fun accessToken(interactive: Boolean): String? ; fun signOut() }
