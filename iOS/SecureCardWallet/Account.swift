import Foundation
import SwiftUI
import CryptoKit
import AuthenticationServices
import Observation
import UIKit
import GoogleSignIn

// MARK: - Configuration (from GoogleService-Info.plist)

enum AppConfig {
    private static let plist: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [:] }
        return dict
    }()
    static var firebaseAPIKey: String? { plist["API_KEY"] as? String }
    static var googleClientID: String? { plist["CLIENT_ID"] as? String }
    static let iCloudContainer = "iCloud.com.picad.securecardwallet"
    static let driveScope = "https://www.googleapis.com/auth/drive.appdata"
}

// MARK: - Session

struct AuthSession: Codable, Equatable {
    var uid: String
    var email: String
    var provider: String          // "password", "apple.com", "google.com"
    var idToken: String
    var refreshToken: String
    var expiresAt: Date

    var providerName: String {
        switch provider { case "apple.com": "Apple"; case "google.com": "Google"; default: "Email" }
    }
}

enum AuthError: LocalizedError, Equatable {
    case notConfigured, cancelled, invalidInput(String), server(String), network

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Sign-in isn't configured in this build."
        case .cancelled: "Sign-in was cancelled."
        case .invalidInput(let m): m
        case .network: "Couldn't reach the server. Check your connection and try again."
        case .server(let code): Self.friendly(code)
        }
    }

    static func friendly(_ code: String) -> String {
        let c = code.components(separatedBy: " ").first ?? code
        switch c {
        case "EMAIL_EXISTS": return "An account with this email already exists. Sign in instead."
        case "EMAIL_NOT_FOUND", "INVALID_PASSWORD", "INVALID_LOGIN_CREDENTIALS": return "Email or password is incorrect."
        case "USER_DISABLED": return "This account has been disabled."
        case "TOO_MANY_ATTEMPTS_TRY_LATER": return "Too many attempts. Please try again later."
        case "WEAK_PASSWORD": return "Password must be at least 8 characters."
        case "INVALID_EMAIL": return "Enter a valid email address."
        case "CREDENTIAL_TOO_OLD_LOGIN_AGAIN", "TOKEN_EXPIRED": return "For security, please sign out and sign in again first."
        case "NEED_CONFIRMATION": return "This email already has an account with another sign-in method. Sign in that way, then add this method in Settings → Sign-in methods."
        case "FEDERATED_USER_ID_ALREADY_LINKED": return "That account is already used by a different Secure Card Wallet account."
        case "PROVIDER_ALREADY_LINKED": return "That sign-in method is already connected."
        default: return "Something went wrong (\(c))."
        }
    }
}

enum Validation {
    static func email(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@"), at != t.startIndex else { return false }
        let domain = t[t.index(after: at)...]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".") && !t.contains(" ")
    }
    static func password(_ s: String) -> String? {
        if s.count < 8 { return "Password must be at least 8 characters." }
        if s.rangeOfCharacter(from: .letters) == nil || s.rangeOfCharacter(from: .decimalDigits) == nil { return "Use letters and numbers in your password." }
        return nil
    }
}

// MARK: - Firebase Auth REST

struct FirebaseAuthREST {
    let apiKey: String
    var session: URLSession = .shared

    private struct TokenResponse: Decodable {
        let idToken: String?; let refreshToken: String?; let expiresIn: String?; let localId: String?; let email: String?
        let needConfirmation: Bool?
    }
    private struct ErrorBody: Decodable { struct E: Decodable { let message: String }; let error: E }

    private func post<T: Decodable>(_ path: String, _ body: [String: Any], host: String = "https://identitytoolkit.googleapis.com/v1/", timeout: TimeInterval = 60) async throws -> T {
        var req = URLRequest(url: URL(string: "\(host)\(path)?key=\(apiKey)")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch { throw AuthError.network }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw AuthError.server((try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.message ?? "HTTP_ERROR")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func makeSession(_ r: TokenResponse, provider: String, fallbackEmail: String = "") throws -> AuthSession {
        if r.needConfirmation == true { throw AuthError.server("NEED_CONFIRMATION") }
        guard let id = r.idToken, let rt = r.refreshToken, let uid = r.localId else { throw AuthError.server("NO_TOKEN") }
        return AuthSession(uid: uid, email: r.email ?? fallbackEmail, provider: provider, idToken: id,
                    refreshToken: rt, expiresAt: Date().addingTimeInterval(Double(r.expiresIn ?? "") ?? 3600))
    }

    func signUp(email: String, password: String) async throws -> AuthSession {
        let r: TokenResponse = try await post("accounts:signUp", ["email": email, "password": password, "returnSecureToken": true])
        return try makeSession(r, provider: "password", fallbackEmail: email)
    }
    func signIn(email: String, password: String) async throws -> AuthSession {
        let r: TokenResponse = try await post("accounts:signInWithPassword", ["email": email, "password": password, "returnSecureToken": true])
        return try makeSession(r, provider: "password", fallbackEmail: email)
    }
    /// Signs in with an identity provider. Pass `linkTo` (current Firebase ID token) to attach it to the signed-in account instead.
    func signInWithIdp(provider: String, idToken: String, nonce: String? = nil, accessToken: String? = nil, linkTo: String? = nil) async throws -> AuthSession {
        var post = "id_token=\(idToken)&providerId=\(provider)"
        if let nonce { post += "&nonce=\(nonce)" }
        if let accessToken { post += "&access_token=\(accessToken)" }
        var body: [String: Any] = ["postBody": post, "requestUri": "http://localhost", "returnIdpCredential": true, "returnSecureToken": true]
        if let linkTo { body["idToken"] = linkTo }
        let r: TokenResponse = try await self.post("accounts:signInWithIdp", body)
        return try makeSession(r, provider: provider)
    }
    /// Provider IDs linked to the account ("password", "google.com", "apple.com").
    func providers(idToken: String) async throws -> (email: String, providers: [String]) {
        struct P: Decodable { let providerId: String }
        struct U: Decodable { let email: String?; let providerUserInfo: [P]?; let passwordHash: String? }
        struct R: Decodable { let users: [U]? }
        let r: R = try await post("accounts:lookup", ["idToken": idToken])
        let u = r.users?.first
        var ids = (u?.providerUserInfo ?? []).map(\.providerId)
        if u?.passwordHash != nil && !ids.contains("password") { ids.append("password") }
        return (u?.email ?? "", ids)
    }
    func linkPassword(idToken: String, email: String, password: String) async throws -> AuthSession {
        let r: TokenResponse = try await post("accounts:update", ["idToken": idToken, "email": email, "password": password, "returnSecureToken": true])
        return try makeSession(r, provider: "password", fallbackEmail: email)
    }
    func unlink(idToken: String, provider: String) async throws {
        struct R: Decodable { let localId: String? }
        let _: R = try await post("accounts:update", ["idToken": idToken, "deleteProvider": [provider]])
    }
    func sendPasswordReset(email: String) async throws {
        struct R: Decodable { let email: String? }
        let _: R = try await post("accounts:sendOobCode", ["requestType": "PASSWORD_RESET", "email": email])
    }
    /// Emails a link that confirms the address belongs to this person.
    func sendConfirmation(idToken: String) async throws {
        struct R: Decodable { let email: String? }
        let _: R = try await post("accounts:sendOobCode", ["requestType": "VERIFY_EMAIL", "idToken": idToken])
    }
    func deleteAccount(idToken: String) async throws {
        struct R: Decodable { let kind: String? }
        let _: R = try await post("accounts:delete", ["idToken": idToken])
    }
    /// Ends this app's "Sign in with Apple" link for the person, as Apple asks when an account is deleted (see `AccountStore.endAppleLink`).
    /// Apple gives the code each time the person signs in or confirms. It works once, for 5 minutes, and only while the account that the ID token belongs to exists.
    /// Firebase does this with the Services ID, team ID, key ID and private key entered in its console under Sign-in method → Apple, and refuses without them.
    /// The time limit is short, because the rest of the deletion waits for the answer.
    func revokeApple(idToken: String, authorizationCode: String) async throws {
        struct R: Decodable {}
        let _: R = try await post("accounts:revokeToken", ["providerId": "apple.com", "tokenType": "CODE", "token": authorizationCode, "idToken": idToken],
                                  host: "https://identitytoolkit.googleapis.com/v2/", timeout: 10)
    }
    func refresh(_ s: AuthSession) async throws -> AuthSession {
        var req = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        req.httpBody = Data("grant_type=refresh_token&refresh_token=\(s.refreshToken)".utf8)
        struct R: Decodable { let id_token: String; let refresh_token: String; let expires_in: String }
        let (data, resp) = try await session.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AuthError.server("TOKEN_EXPIRED") }
        let r = try JSONDecoder().decode(R.self, from: data)
        var n = s; n.idToken = r.id_token; n.refreshToken = r.refresh_token
        n.expiresAt = Date().addingTimeInterval(Double(r.expires_in) ?? 3600)
        return n
    }
}

enum IDToken {
    private static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var b = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }
    /// Seconds between the last real sign-in and this token. Uses the server's times only, so a wrong clock here doesn't matter.
    static func signInAge(_ token: String) -> Int? {
        guard let c = claims(token), let issued = c["iat"] as? Int, let signedIn = c["auth_time"] as? Int else { return nil }
        return issued - signedIn
    }
    /// Whether the token says its email is confirmed. Only used to guide the person; the server's rules decide.
    static func emailConfirmed(_ token: String) -> Bool { claims(token)?["email_verified"] as? Bool ?? false }
}

// MARK: - Apple nonce

enum AppleNonce {
    static func random(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
    static func sha256(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
}

extension ASAuthorizationAppleIDCredential {
    /// The code for `FirebaseAuthREST.revokeApple`, as text.
    var authorizationCodeText: String? { authorizationCode.flatMap { String(data: $0, encoding: .utf8) } }
}

// MARK: - Google

@MainActor enum GoogleAuth {
    static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }
    static func configure() {
        guard let id = AppConfig.googleClientID else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: id)
    }
    /// Signs in to Google (with Drive app-data scope) and returns (idToken, accessToken, email).
    static func signIn(includeDrive: Bool = true) async throws -> (String, String, String) {
        guard AppConfig.googleClientID != nil else { throw AuthError.notConfigured }
        configure()
        guard let vc = topViewController() else { throw AuthError.cancelled }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: vc, hint: nil, additionalScopes: includeDrive ? [AppConfig.driveScope] : [])
            guard let id = result.user.idToken?.tokenString else { throw AuthError.cancelled }
            return (id, result.user.accessToken.tokenString, result.user.profile?.email ?? "")
        } catch let e as AuthError { throw e } catch { throw AuthError.cancelled }
    }
    /// Access token with the Drive scope, asking the user to grant it if needed.
    static func driveAccessToken(interactive: Bool) async throws -> String {
        configure()
        var user = GIDSignIn.sharedInstance.currentUser
        if user == nil { user = try? await GIDSignIn.sharedInstance.restorePreviousSignIn() }
        if user == nil {
            guard interactive else { throw BackupError.notConnected }
            _ = try await signIn(includeDrive: true)
            user = GIDSignIn.sharedInstance.currentUser
        }
        guard var u = user else { throw BackupError.notConnected }
        if !(u.grantedScopes ?? []).contains(AppConfig.driveScope) {
            guard interactive, let vc = topViewController() else { throw BackupError.notConnected }
            u = try await u.addScopes([AppConfig.driveScope], presenting: vc).user
        }
        let fresh = try await u.refreshTokensIfNeeded()
        return fresh.accessToken.tokenString
    }
    static var hasDrive: Bool { GIDSignIn.sharedInstance.currentUser?.grantedScopes?.contains(AppConfig.driveScope) == true }
    static var connectedEmail: String? { GIDSignIn.sharedInstance.currentUser?.profile?.email }
    static func signOut() { GIDSignIn.sharedInstance.signOut() }
}

// MARK: - Account store

@Observable final class AccountStore {
    private(set) var session: AuthSession?
    var busy = false
    var errorMessage: String?
    /// The recovery code has been saved by the user (or restored) for this account.
    private(set) var recoveryReady: Bool
    private let mock: Bool
    private let persist: Bool
    private let api: FirebaseAuthREST?

    var isSignedIn: Bool { session != nil }
    var recoveryCode: String? { persist ? Keychain.get("recovery.code").flatMap { String(data: $0, encoding: .utf8) } : mockCode }
    private var mockCode: String?

    init(mock: Bool = false, signedIn: Bool = false) {
        self.mock = mock
        self.persist = !mock
        api = AppConfig.firebaseAPIKey.map { FirebaseAuthREST(apiKey: $0) }
        if mock {
            session = signedIn ? AuthSession(uid: "uitest", email: "tester@example.com", provider: "password", idToken: "t", refreshToken: "r", expiresAt: .distantFuture) : nil
            mockCode = signedIn ? "ABCD-EFGH-JKMN-PQRS-TVWX-YZ01" : nil
            recoveryReady = signedIn
        } else {
            recoveryReady = false
            reload()
        }
    }
    /// For tests: signed in, with the given server, and nothing is saved.
    init(session: AuthSession, api: FirebaseAuthREST) {
        mock = false; persist = false; recoveryReady = false
        self.api = api; self.session = session
    }

    /// Reads the saved sign-in. Called again when it couldn't be read at launch, because the device was locked.
    func reload() {
        guard persist, session == nil else { return }
        session = Keychain.get("auth.session").flatMap { try? JSONDecoder().decode(AuthSession.self, from: $0) }
        recoveryReady = Keychain.get("recovery.code") != nil && UserDefaults.standard.bool(forKey: "recovery.confirmed")
    }

    @MainActor private func run(_ work: () async throws -> AuthSession) async {
        busy = true; errorMessage = nil
        defer { busy = false }
        do { set(try await work()) }
        catch AuthError.cancelled {}
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func set(_ s: AuthSession?) {
        if let prev = session, let s, prev.uid != s.uid { clearRecovery() }
        session = s
        guard persist else { return }
        if let s, let d = try? JSONEncoder().encode(s) { Keychain.set(d, for: "auth.session") } else { Keychain.delete("auth.session") }
    }

    @MainActor func email(signUp: Bool, email: String, password: String) async {
        let e = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard Validation.email(e) else { errorMessage = AuthError.invalidInput("Enter a valid email address.").errorDescription; return }
        if signUp, let p = Validation.password(password) { errorMessage = p; return }
        if mock {
            await run { AuthSession(uid: "mock-\(e)", email: e, provider: "password", idToken: "t", refreshToken: "r", expiresAt: .distantFuture) }
            return
        }
        guard let api else { errorMessage = AuthError.notConfigured.errorDescription; return }
        await run { signUp ? try await api.signUp(email: e, password: password) : try await api.signIn(email: e, password: password) }
    }

    @MainActor func resetPassword(email: String) async -> Bool {
        guard let api, Validation.email(email) else { errorMessage = "Enter your email address first."; return false }
        do { try await api.sendPasswordReset(email: email.trimmingCharacters(in: .whitespaces)); return true }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription; return false }
    }

    @MainActor func apple(_ result: Result<ASAuthorization, Error>, rawNonce: String) async {
        switch result {
        case .failure(let e):
            if (e as? ASAuthorizationError)?.code != .canceled { errorMessage = e.localizedDescription }
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                errorMessage = "Apple didn't return an identity token."; return
            }
            guard let api else { errorMessage = AuthError.notConfigured.errorDescription; return }
            let received = Date()
            await run {
                let s = try await api.signInWithIdp(provider: "apple.com", idToken: token, nonce: rawNonce)
                keep(appleCode: cred.authorizationCodeText, received: received)
                return s
            }
        }
    }

    @MainActor func google() async {
        guard let api else { errorMessage = AuthError.notConfigured.errorDescription; return }
        await run {
            let (id, access, email) = try await GoogleAuth.signIn(includeDrive: true)
            var s = try await api.signInWithIdp(provider: "google.com", idToken: id, accessToken: access)
            if s.email.isEmpty { s.email = email }
            return s
        }
    }

    // MARK: Tokens & linked sign-in methods
    var providers: [String] = []
    var linkMessage: String?

    /// `renew` asks for a new token even if this one is still valid, to pick up a just-confirmed email.
    @MainActor func freshToken(renew: Bool = false) async throws -> String {
        guard var s = session else { throw AuthError.notConfigured }
        if mock { return s.idToken }
        guard let api else { throw AuthError.notConfigured }
        if renew || s.expiresAt.timeIntervalSinceNow < 120 { s = try await api.refresh(s); set(s) }
        return s.idToken
    }

    /// Sends the confirmation link; returns what to tell the person.
    @MainActor func sendConfirmation() async -> String {
        do {
            guard let api else { throw AuthError.notConfigured }
            try await api.sendConfirmation(idToken: try await freshToken())
            return "Link sent to \(session?.email ?? "your email"). Open it, then come back and tap “I've confirmed”."
        } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    @MainActor func refreshProviders() async {
        if mock { providers = [session?.provider ?? "password"]; return }
        guard let api, let t = try? await freshToken(), let r = try? await api.providers(idToken: t) else { return }
        providers = r.providers
        if var s = session, s.email.isEmpty, !r.email.isEmpty { s.email = r.email; set(s) }
    }

    @MainActor private func linking(_ name: String, _ work: (String, FirebaseAuthREST) async throws -> AuthSession) async -> Bool {
        guard let api else { errorMessage = AuthError.notConfigured.errorDescription; return false }
        busy = true; errorMessage = nil; linkMessage = nil
        defer { busy = false }
        do {
            let t = try await freshToken()
            var n = try await work(t, api)
            if let old = session, n.uid == old.uid { n.provider = old.provider; if n.email.isEmpty { n.email = old.email } }
            set(n)
            await refreshProviders()
            linkMessage = "\(name) connected. You can now sign in with it on any device."
            return true
        } catch AuthError.cancelled { return false }
        catch {
            let m = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            errorMessage = m; linkMessage = m; return false
        }
    }

    @MainActor func linkGoogle() async {
        _ = await linking("Google") { t, api in
            let (id, access, _) = try await GoogleAuth.signIn(includeDrive: true)
            return try await api.signInWithIdp(provider: "google.com", idToken: id, accessToken: access, linkTo: t)
        }
    }

    @MainActor func link(apple result: Result<ASAuthorization, Error>, rawNonce: String) async {
        guard case .success(let auth) = result, let cred = auth.credential as? ASAuthorizationAppleIDCredential,
              let d = cred.identityToken, let token = String(data: d, encoding: .utf8) else { return }
        let received = Date()
        let linked = await linking("Apple") { t, api in try await api.signInWithIdp(provider: "apple.com", idToken: token, nonce: rawNonce, linkTo: t) }
        if linked { keep(appleCode: cred.authorizationCodeText, received: received) }
    }

    @MainActor func linkPassword(email: String, password: String) async -> Bool {
        let e = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard Validation.email(e) else { errorMessage = "Enter a valid email address."; return false }
        if let p = Validation.password(password) { errorMessage = p; return false }
        return await linking("Email & password") { t, api in try await api.linkPassword(idToken: t, email: e, password: password) }
    }

    @MainActor func unlink(_ provider: String) async {
        guard providers.count > 1, let api else { return }
        busy = true; defer { busy = false }
        do {
            try await api.unlink(idToken: try await freshToken(), provider: provider)
            if provider == "google.com" { GoogleAuth.signOut() }
            await refreshProviders()
            if var s = session, s.provider == provider, let other = providers.first { s.provider = other; set(s) }
            linkMessage = nil
        } catch { linkMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    // Recovery code
    func storeRecoveryCode(_ code: String, confirmed: Bool) {
        let n = RecoveryCode.format(RecoveryCode.normalize(code))
        if persist { Keychain.set(Data(n.utf8), for: "recovery.code"); UserDefaults.standard.set(confirmed, forKey: "recovery.confirmed") }
        else { mockCode = n }
        recoveryReady = confirmed
    }
    private func clearRecovery() {
        if persist { Keychain.delete("recovery.code"); UserDefaults.standard.removeObject(forKey: "recovery.confirmed") }
        mockCode = nil; recoveryReady = false
    }

    @MainActor func signOut() {
        GoogleAuth.signOut()
        clearRecovery()
        set(nil)
        providers = []; appleCode = nil; appleDone = false
    }

    // MARK: Ending the "Sign in with Apple" link
    /// The newest code from Apple and when it came. Deleting the account uses it to end the link. Kept in memory only.
    private var appleCode: (text: String, received: Date)?
    /// Apple's limit is 5 minutes. The last one is kept for sending the code.
    private var usableAppleCode: String? { appleCode.flatMap { $0.received.timeIntervalSinceNow > -4 * 60 ? $0.text : nil } }
    /// The person confirmed it's them, Apple couldn't help, or the code was used: the deletion no longer waits for a code.
    private var appleDone = false
    var usesApple: Bool { providers.contains("apple.com") || session?.provider == "apple.com" }

    /// Holds on to the code that came with a sign-in or a confirmation, once Firebase has accepted that for this account.
    func keep(appleCode code: String?, received: Date = Date()) { if let code { appleCode = (code, received) } }

    /// Takes this app off the person's "Sign in with Apple" list, if there is a code for that. The deletion goes on whatever comes of it.
    @MainActor func endAppleLink(_ access: AccountDeletion.Access) async {
        guard usesApple, let code = usableAppleCode else { return }
        appleCode = nil; appleDone = true   // it works only once
        guard !mock, let api else { return }
        try? await api.revokeApple(idToken: access.token, authorizationCode: code)
    }

    // MARK: Confirming it's you
    /// Set when the person has to confirm it's them before their account is deleted (see `deletionAccess`).
    var needsReauth = false
    /// Whether they are asked to do that with Apple if they can, because that gives a code. Any other method works too.
    private(set) var appleFirst = false
    func askToConfirm() { appleFirst = usesApple && usableAppleCode == nil; needsReauth = true }

    /// Confirms the signed-in person again (Firebase asks for this before deleting an account).
    /// Only succeeds for the same account; nothing on this device changes otherwise.
    @MainActor private func reauthenticate(_ work: (FirebaseAuthREST) async throws -> AuthSession) async -> Bool {
        guard let old = session else { return false }
        if mock { needsReauth = false; appleDone = true; return true }
        guard let api else { errorMessage = AuthError.notConfigured.errorDescription; return false }
        busy = true; errorMessage = nil
        defer { busy = false }
        do {
            var n = try await work(api)
            guard n.uid == old.uid else {
                errorMessage = "That's a different account. Confirm with the sign-in you use for \(old.email.isEmpty ? "this wallet" : old.email)."
                return false
            }
            n.provider = old.provider; if n.email.isEmpty { n.email = old.email }
            set(n); needsReauth = false; appleDone = true
            return true
        } catch AuthError.cancelled { return false }
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription; return false }
    }
    @MainActor func reauthenticate(password: String) async -> Bool {
        let e = session?.email ?? ""
        return await reauthenticate { try await $0.signIn(email: e, password: password) }
    }
    @MainActor func reauthenticateGoogle() async -> Bool {
        await reauthenticate { api in
            let (id, access, _) = try await GoogleAuth.signIn(includeDrive: GoogleAuth.hasDrive)   // keep Drive access: its backup is deleted next
            return try await api.signInWithIdp(provider: "google.com", idToken: id, accessToken: access)
        }
    }
    @MainActor func reauthenticate(apple result: Result<ASAuthorization, Error>, rawNonce: String) async -> Bool {
        if case .failure(let e) = result, (e as? ASAuthorizationError)?.code != .canceled { appleDone = true }   // Apple can't help now, so the next try goes on without it
        guard case .success(let auth) = result, let cred = auth.credential as? ASAuthorizationAppleIDCredential,
              let d = cred.identityToken, let token = String(data: d, encoding: .utf8) else { return false }
        return await reauthenticate(appleToken: token, code: cred.authorizationCodeText, rawNonce: rawNonce)
    }
    @MainActor func reauthenticate(appleToken token: String, code: String?, rawNonce: String) async -> Bool {
        let received = Date()
        guard await reauthenticate({ try await $0.signInWithIdp(provider: "apple.com", idToken: token, nonce: rawNonce) }) else { return false }
        keep(appleCode: code, received: received)
        return true
    }

    /// Whether this account is being deleted right now (see `AccountSection.delete`).
    var deleting = false

    /// A new token for deleting this account. Throws, with nothing deleted, when the person has to confirm it's them first:
    /// the last sign-in is too old for Firebase to allow it (over about 5 minutes), or there is no code yet to end the "Sign in with Apple" link.
    @MainActor func deletionAccess() async throws -> AccountDeletion.Access {
        guard var s = session else { throw AuthError.notConfigured }
        if !mock {
            guard let api else { throw AuthError.notConfigured }
            s = try await api.refresh(s); set(s)
            guard AccountDeletion.recentSignIn(s.idToken) else { throw AuthError.server("CREDENTIAL_TOO_OLD_LOGIN_AGAIN") }
        }
        guard !usesApple || usableAppleCode != nil || appleDone else { throw AuthError.server("CREDENTIAL_TOO_OLD_LOGIN_AGAIN") }
        return AccountDeletion.Access(uid: s.uid, email: s.email, token: s.idToken)
    }
    /// Deletes the Firebase account and signs out.
    @MainActor func deleteAccount(_ access: AccountDeletion.Access) async throws {
        if !mock {
            guard let api else { throw AuthError.notConfigured }
            try await api.deleteAccount(idToken: access.token)
        }
        signOut()
    }
}

/// Order of an account deletion: its data first, then the account, so nothing is left on the server without an owner.
enum AccountDeletion {
    struct Access: Equatable { let uid: String, email: String, token: String }
    enum Outcome: Equatable { case done, needsReauth, failed(String) }

    private static let reauthCodes = ["CREDENTIAL_TOO_OLD_LOGIN_AGAIN", "TOKEN_EXPIRED", "USER_TOKEN_EXPIRED", "INVALID_ID_TOKEN"]
    static func needsReauth(_ code: String) -> Bool { reauthCodes.contains(where: code.hasPrefix) }
    /// Firebase's limit is 5 minutes. The last one is kept for deleting the data.
    static func recentSignIn(_ token: String) -> Bool { (IDToken.signInAge(token) ?? .max) < 4 * 60 }

    /// A failure stops everything after it. The account and this device's items are still there then, so the person can try again.
    @MainActor static func run(prepare: @MainActor () async throws -> Access, removeData: @MainActor (Access) async throws -> Void,
                               deleteAccount: @MainActor (Access) async throws -> Void, wipe: @MainActor () -> Void) async -> Outcome {
        do { let access = try await prepare(); try await removeData(access); try await deleteAccount(access) }
        catch AuthError.server(let code) where needsReauth(code) { return .needsReauth }
        catch let e as AuthError { return .failed(e.localizedDescription) }
        catch is URLError { return .failed(AuthError.network.localizedDescription) }
        catch { return .failed("Couldn't delete all your data, so your account is still here. Try again.") }
        wipe()
        return .done
    }
}
