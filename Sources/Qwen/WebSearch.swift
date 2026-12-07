import Foundation

enum SearchProvider: String, CaseIterable, Identifiable {
    case tavily, you

    var id: Self { self }

    var label: String {
        switch self {
        case .tavily: "Tavily"
        case .you: "You.com"
        }
    }

    var keyStorage: String {
        switch self {
        case .tavily: WebSearch.tavilyKeyKey
        case .you: WebSearch.youKeyKey
        }
    }

    var signupURL: URL? {
        switch self {
        case .tavily: URL(string: "https://app.tavily.com")
        case .you: URL(string: "https://you.com/platform")
        }
    }
}

/// One web result handed to the model and listed under the reply.
struct SearchResult: Codable, Hashable, Sendable {
    var title: String
    var url: String
    var snippet: String
    var date: String?

    var host: String {
        URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? url
    }
}

enum WebSearchError: LocalizedError {
    case noKey(SearchProvider)
    case http(Int)

    var errorDescription: String? {
        switch self {
        case let .noKey(provider): "Add your \(provider.label) key in Settings to search the web."
        case let .http(code): "Search failed (error \(code))."
        }
    }
}

/// Web search before answering, with Tavily or You.com (chosen in Settings).
enum WebSearch {
    static let autoKey = "searchAuto"
    static let providerKey = "searchProvider"
    static let tavilyKeyKey = "tavilyKey"
    static let youKeyKey = "youKey"

    static var provider: SearchProvider {
        SearchProvider(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "") ?? .tavily
    }

    /// On unless turned off in Settings.
    static var autoEnabled: Bool {
        UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true
    }

    static func key(for provider: SearchProvider) -> String {
        (UserDefaults.standard.string(forKey: provider.keyStorage) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Searches with the chosen provider; if that fails (out of searches, bad key) and the other
    /// provider has a key, tries that one.
    static func search(_ query: String) async throws -> [SearchResult] {
        let first = provider
        let second: SearchProvider = first == .tavily ? .you : .tavily
        do {
            return try await search(query, with: first)
        } catch {
            guard !key(for: second).isEmpty else { throw error }
            return try await search(query, with: second)
        }
    }

    private static func search(_ query: String, with provider: SearchProvider) async throws -> [SearchResult] {
        let key = key(for: provider)
        guard !key.isEmpty else { throw WebSearchError.noKey(provider) }
        let trimmed = String(query.prefix(380))
        switch provider {
        case .tavily: return try await tavily(trimmed, key: key)
        case .you: return try await you(trimmed, key: key)
        }
    }

    // POST https://api.tavily.com/search
    private static func tavily(_ query: String, key: String) async throws -> [SearchResult] {
        struct Body: Encodable {
            let query: String
            var max_results = 5
            var search_depth = "basic"
        }
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String?
                let content: String?
                let published_date: String?
            }

            let results: [Item]?
        }

        guard let url = URL(string: "https://api.tavily.com/search") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Body(query: query))
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        return (response.results ?? []).compactMap { item in
            guard let link = item.url else { return nil }
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: item.content ?? "", date: item.published_date
            )
        }
    }

    // POST https://ydc-index.io/v1/search
    private static func you(_ query: String, key: String) async throws -> [SearchResult] {
        struct Body: Encodable {
            let query: String
            var count = 5
        }
        struct Response: Decodable {
            struct Results: Decodable {
                struct Item: Decodable {
                    let url: String?
                    let title: String?
                    let description: String?
                    let snippets: [String]?
                    let page_age: String?
                }

                let web: [Item]?
            }

            let results: Results?
        }

        guard let url = URL(string: "https://ydc-index.io/v1/search") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        request.httpBody = try JSONEncoder().encode(Body(query: query))
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        return (response.results?.web ?? []).prefix(5).compactMap { item in
            guard let link = item.url else { return nil }
            let text = ([item.description ?? ""] + (item.snippets ?? [])).filter { !$0.isEmpty }
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: text.joined(separator: " "), date: item.page_age
            )
        }
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw WebSearchError.http(code) }
        return data
    }

    /// The system text that puts today's date and the results in front of the model.
    static func context(for results: [SearchResult]) -> String {
        var lines = [
            "Web search results for the user's latest message are below. Answer from them, preferring the newest.",
            "Give only the answer, in one to three sentences. No citation markers, no notes about sources, dates or seasons unless asked.",
            "If the results don't answer the question, say so in one sentence instead of guessing.",
            "",
        ]
        for (index, result) in results.enumerated() {
            let date = result.date.map { " (\($0))" } ?? ""
            lines.append("[\(index + 1)] \(result.title)\(date) — \(result.url)")
            lines.append(String(result.snippet.prefix(900)))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
