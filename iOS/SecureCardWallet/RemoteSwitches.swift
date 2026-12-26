import Foundation

/// Remote switches: turn a cloud feature off for everyone without shipping a new build,
/// for example if a sync or sharing bug could damage data.
///
/// The app reads a static file on its own website (site/public/switches.json, deployed
/// with Firebase Hosting). The request sends nothing about the user: no account, no
/// cookies, no ids. If the file can't be read, the last known values stay (default: on).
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

    static func refresh() async {
        let session = URLSession(configuration: .ephemeral)
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        guard let (data, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        apply(data)
    }
}
