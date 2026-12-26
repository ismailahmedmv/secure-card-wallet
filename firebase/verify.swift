import Foundation
import CryptoKit
let email = try! String(contentsOfFile: "/tmp/qa_email"), code = try! String(contentsOfFile: "/tmp/qa_code")
func post(_ url: String, _ body: [String: Any], _ tok: String? = nil, method: String = "POST") async throws -> Any {
    var r = URLRequest(url: URL(string: url)!); r.httpMethod = method
    if method == "POST" { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    if let tok { r.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization") }
    return try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: r).0)
}
let auth = try await post("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=AIzaSyA-0EHDIAMe-uF0coZ7SvsBBigyfrZF1EE", ["email": email, "password": ProcessInfo.processInfo.environment["SCW_TEST_PASSWORD"]!, "returnSecureToken": true]) as! [String: Any]
let tok = auth["idToken"] as! String, uid = auth["localId"] as! String
let base = "https://firestore.googleapis.com/v1/projects/card-wallet-c992e/databases/(default)/documents"
let meta = (try await post("\(base)/vaults/\(uid)", [:], tok, method: "GET") as! [String: Any])["fields"] as! [String: Any]
let salt = Data(base64Encoded: (meta["salt"] as! [String: String])["stringValue"]!)!
let norm = code.uppercased().filter { "0123456789ABCDEFGHJKMNPQRSTVWXYZ".contains($0) }
let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(norm.utf8)), salt: salt, info: Data("securecardwallet-sync-v1".utf8), outputByteCount: 32)
let docs = (try await post("\(base)/vaults/\(uid)/items", [:], tok, method: "GET") as! [String: Any])["documents"] as? [[String: Any]] ?? []
print("items:", docs.count)
for d in docs { let f = d["fields"] as! [String: Any]; let box = (f["box"] as! [String: String])["stringValue"]!
    let plain = try AES.GCM.open(try AES.GCM.SealedBox(combined: Data(base64Encoded: box)!), using: key); print(String(data: plain, encoding: .utf8)!) }
