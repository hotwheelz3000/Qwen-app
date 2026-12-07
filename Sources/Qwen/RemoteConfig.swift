import Foundation

/// Settings the app reads from config/app.json in the GitHub repo, so search words, prompt lines and
/// limits can change without a new build. Fetched at launch and when the app comes back; the last
/// good copy is kept on the phone, and the built-in values apply to anything it leaves out.
enum RemoteConfig {
    struct Values: Codable, Sendable {
        /// Extra words or phrases that always mean "search the web".
        var searchWords: [String]?
        /// Extra words or phrases that mean "answer without searching".
        var noSearchWords: [String]?
        /// Extra words that mean "read the whole page" (like recipe, steps).
        var pageWords: [String]?
        /// Extra lines added to the model's instructions.
        var systemLines: [String]?
        /// Extra lines added to the instructions that come with search results.
        var answerRules: [String]?
        var maxResults: Int?
        var snippetChars: Int?
        var pageChars: Int?
        /// ESPN scores on or off.
        var espn: Bool?
        /// Use the brain on the Mac when it's installed.
        var brain: Bool?
    }

    static let url = URL(string: "https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/config/app.json")
    private static let storageKey = "remoteConfig"

    static var current: Values {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let values = try? JSONDecoder().decode(Values.self, from: data)
        else { return Values() }
        return values
    }

    static func refresh() async {
        guard let url else { return }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(Values.self, from: data)) != nil
        else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    static func lowercased(_ list: [String]?) -> [String] {
        (list ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
    }
}
