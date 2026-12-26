import Foundation

/// Remote switches: turn a cloud feature off for everyone without shipping a new build,
/// for example if a sync or sharing bug could damage data.
///
/// The app reads a static file on its own website (site/public/switches.json, deployed
/// with Firebase Hosting). The request sends nothing about the user: no account, no
/// cookies, no ids. If the file can't be read, the last known values stay (default: on).
/// It is read when the app starts, and again before every sync for as long as sync is off.
enum RemoteSwitches {
    static let url = URL(string: "https://card-wallet-c992e.web.app/switches.json")!
    static let known = ["sync", "sharing"]

    static var sync: Bool { value("sync") }
    static var sharing: Bool { value("sharing") }

    static func value(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "switch." + key) as? Bool ?? true
    }

    /// Stores the known switches found in the file. Unknown keys and non-true/false values are ignored.
    static func apply(_ data: Data, defaults: UserDefaults = .standard) {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        for key in known {
            if let n = dict[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { defaults.set(n.boolValue, forKey: "switch." + key) }
        }
    }

    /// Stores nothing on the device. Only tests replace it, to answer the request themselves.
    static var session = URLSession(configuration: .ephemeral)

    static func refresh() async {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpShouldHandleCookies = false
        guard let (data, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        apply(data)
    }
}
