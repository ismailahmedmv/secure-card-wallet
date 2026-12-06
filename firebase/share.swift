import Foundation
import CryptoKit
let KEY = "AIzaSyA-0EHDIAMe-uF0coZ7SvsBBigyfrZF1EE", base = "https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents"
func req(_ m: String, _ url: String, _ body: Any? = nil, _ tok: String? = nil) async throws -> Any {
    var r = URLRequest(url: URL(string: url)!); r.httpMethod = m
    if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let tok { r.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization") }
    let (d, resp) = try await URLSession.shared.data(for: r)
    if (resp as! HTTPURLResponse).statusCode >= 300 { print("HTTP", (resp as! HTTPURLResponse).statusCode, String(data: d, encoding: .utf8)!.prefix(200)) }
    return (try? JSONSerialization.jsonObject(with: d)) ?? [:]
}
func s(_ v: String) -> [String: String] { ["stringValue": v] }
func hash(_ e: String) -> String { SHA256.hash(data: Data(e.lowercased().utf8)).map { String(format: "%02x", $0) }.joined() }
func sv(_ f: [String: Any], _ k: String) -> String { (f[k] as? [String: Any])?["stringValue"] as? String ?? "" }
let mode = CommandLine.arguments[1]
let bEmail = "scw.qa.b.\(Int(Date().timeIntervalSince1970))@example.com"
func signIn(_ email: String, signUp: Bool) async throws -> (String, String) {
    let a = try await req("POST", "https://identitytoolkit.googleapis.com/v1/accounts:\(signUp ? "signUp" : "signInWithPassword")?key=\(KEY)", ["email": email, "password": "QaTest2026", "returnSecureToken": true]) as! [String: Any]
    return (a["idToken"] as! String, a["localId"] as! String)
}
if mode == "setup" {
    let (tok, uid) = try await signIn(bEmail, signUp: true)
    let k = P256.KeyAgreement.PrivateKey(); let pub = k.publicKey.x963Representation.base64EncodedString()
    _ = try await req("PATCH", "\(base)/directory/\(hash(bEmail))", ["fields": ["uid": s(uid), "pub": s(pub), "updatedAt": ["integerValue": "1"]]], tok)
    try JSONSerialization.data(withJSONObject: ["email": bEmail, "priv": k.rawRepresentation.base64EncodedString()]).write(to: URL(fileURLWithPath: "/tmp/b.json"))
    print("B ready", bEmail)
} else {
    let b = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "/tmp/b.json"))) as! [String: String]
    let (tok, uid) = try await signIn(b["email"]!, signUp: false)
    let k = try P256.KeyAgreement.PrivateKey(rawRepresentation: Data(base64Encoded: b["priv"]!)!)
    if mode == "recv" {
        let q: [String: Any] = ["structuredQuery": ["from": [["collectionId": "shares"]], "where": ["fieldFilter": ["field": ["fieldPath": "to"], "op": "EQUAL", "value": s(uid)]]]]
        let rows = try await req("POST", "\(base):runQuery", q, tok) as! [[String: Any]]
        for r in rows { guard let d = r["document"] as? [String: Any], let f = d["fields"] as? [String: Any] else { continue }
            let epk = Data(base64Encoded: sv(f, "epk"))!, salt = Data(base64Encoded: sv(f, "salt"))!
            let z = try k.sharedSecretFromKeyAgreement(with: try P256.KeyAgreement.PublicKey(x963Representation: epk))
            let key = z.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("securecardwallet-share-v1".utf8) + epk + k.publicKey.x963Representation, outputByteCount: 32)
            let plain = try AES.GCM.open(try AES.GCM.SealedBox(combined: Data(base64Encoded: sv(f, "box"))!), using: key)
            print("RECEIVED from", sv(f, "fromEmail"), "mode", sv(f, "mode"), ":", String(data: plain, encoding: .utf8)!) }
        print("inbox count", rows.filter { $0["document"] != nil }.count)
    } else if mode == "send" {
        let aEmail = try String(contentsOfFile: "/tmp/qa_email")
        let d = (try await req("GET", "\(base)/directory/\(hash(aEmail))", nil, tok) as! [String: Any])["fields"] as! [String: Any]
        let rpk = Data(base64Encoded: sv(d, "pub"))!
        let e = P256.KeyAgreement.PrivateKey(); let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let z = try e.sharedSecretFromKeyAgreement(with: try P256.KeyAgreement.PublicKey(x963Representation: rpk))
        let key = z.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("securecardwallet-share-v1".utf8) + e.publicKey.x963Representation + rpk, outputByteCount: 32)
        let payload = #"{"v":1,"kind":"bankCard","title":"Shared Mastercard","number":"5555555555554444","holder":"IOS SENDER","expiry":"11/29","cvv":"999","pin":"","login":"","secret":"","website":"","notes":"from iOS crypto","colorIndex":4}"#
        let box = try AES.GCM.seal(Data(payload.utf8), using: key).combined!.base64EncodedString()
        let now = Int(Date().timeIntervalSince1970 * 1000)
        _ = try await req("POST", "\(base)/shares", ["fields": ["from": s(uid), "fromEmail": s(b["email"]!), "to": s(sv(d, "uid")), "toEmail": s(aEmail), "mode": s("keep"), "kind": s("bankCard"),
            "epk": s(e.publicKey.x963Representation.base64EncodedString()), "salt": s(salt.base64EncodedString()), "box": s(box),
            "createdAt": ["integerValue": "\(now)"], "expiresAt": ["integerValue": "\(now + 86_400_000)"]]], tok)
        print("SENT keep share to", aEmail)
    }
}
