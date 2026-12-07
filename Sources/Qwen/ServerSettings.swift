import Foundation

/// Where the llama server lives. Edited in Settings (stored with @AppStorage under these keys).
enum ServerSettings {
    static let urlKey = "serverURL"
    static let awayURLKey = "awayURL"
    static let apiKeyKey = "apiKey"
    static let systemPromptKey = "systemPrompt"
    static let controlPortKey = "controlPort"
    static let defaultURL = "http://192.168.1.172:8080"
    static let defaultControlPort = 8081

    /// The home Wi-Fi address, or (away == true) the Tailscale address.
    static func baseURLString(away: Bool) -> String {
        if away {
            return UserDefaults.standard.string(forKey: awayURLKey) ?? ""
        }
        return UserDefaults.standard.string(forKey: urlKey) ?? defaultURL
    }

    static var hasAwayURL: Bool {
        !baseURLString(away: true).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static var apiKey: String {
        (UserDefaults.standard.string(forKey: apiKeyKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var systemPrompt: String {
        (UserDefaults.standard.string(forKey: systemPromptKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var controlPort: Int {
        let saved = UserDefaults.standard.integer(forKey: controlPortKey)
        return saved > 0 ? saved : defaultControlPort
    }

    /// A URL on the control helper: same host as the server, port 8081 by default.
    static func controlEndpoint(_ path: String, away: Bool) -> URL? {
        guard let server = endpoint(path, away: away),
              var parts = URLComponents(url: server, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.port = controlPort
        return parts.url
    }

    /// Builds a URL on the server. Accepts "192.168.1.172:8080", "http://host:8080/" or ".../v1".
    static func endpoint(_ path: String, away: Bool) -> URL? {
        var base = baseURLString(away: away).trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { return nil }
        if !base.contains("://") { base = "http://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { base.removeLast(3) }
        return URL(string: base + path)
    }
}
