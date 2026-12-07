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

/// What a search gives back: the results, plus Tavily's own short answer when it has one.
struct SearchOutcome: Sendable {
    var results: [SearchResult]
    var summary: String?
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
    static func search(_ query: String) async throws -> SearchOutcome {
        let first = provider
        let second: SearchProvider = first == .tavily ? .you : .tavily
        do {
            return try await search(query, with: first)
        } catch {
            guard !key(for: second).isEmpty else { throw error }
            return try await search(query, with: second)
        }
    }

    private static func search(_ query: String, with provider: SearchProvider) async throws -> SearchOutcome {
        let key = key(for: provider)
        guard !key.isEmpty else { throw WebSearchError.noKey(provider) }
        let trimmed = String(freshQuery(query).prefix(380))
        switch provider {
        case .tavily: return try await tavily(trimmed, key: key)
        case .you: return SearchOutcome(results: try await you(trimmed, key: key), summary: nil)
        }
    }

    // POST https://api.tavily.com/search
    private static func tavily(_ query: String, key: String) async throws -> SearchOutcome {
        struct Body: Encodable {
            let query: String
            var max_results = 8
            var search_depth = "basic"
            var include_answer = "basic"
            var include_published_date = true
        }
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String?
                let content: String?
                let published_date: String?
            }

            let results: [Item]?
            let answer: String?
        }

        guard let url = URL(string: "https://api.tavily.com/search") else { return SearchOutcome(results: []) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Body(query: query))
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        let results: [SearchResult] = (response.results ?? []).compactMap { item in
            guard let link = item.url else { return nil }
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: item.content ?? "", date: item.published_date
            )
        }
        let summary = response.answer?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SearchOutcome(results: newestFirst(results), summary: summary?.isEmpty == false ? summary : nil)
    }

    /// Dated results first, newest at the top; undated ones keep their order after them.
    static func newestFirst(_ results: [SearchResult]) -> [SearchResult] {
        let dated = results.enumerated().map { (offset: $0.offset, result: $0.element, date: parseDate($0.element.date)) }
        return dated.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (left?, right?): left > right
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): lhs.offset < rhs.offset
            }
        }
        .map(\.result)
    }

    /// Reads the date formats search providers use (ISO 8601, RFC 1123, plain yyyy-MM-dd).
    static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// Searches lean on what's newest: a question with no year gets "as of <month year>" added.
    static func freshQuery(_ query: String) -> String {
        let hasYear = query.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) != nil
        guard !hasYear else { return query }
        let now = Date().formatted(.dateTime.month(.wide).year())
        return "\(query) (as of \(now))"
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

    /// The block put in front of the user's question when a search ran.
    static func context(for results: [SearchResult], summary: String?) -> String {
        var lines = [
            "Web search results (they are newer than your training data: trust them over what you remember):",
            "",
        ]
        if let summary {
            lines.append("Search summary: \(summary)")
            lines.append("")
        }
        lines.append("Results are listed newest first.")
        lines.append("")
        for (index, result) in results.prefix(6).enumerated() {
            let date = result.date.map { " (published \($0))" } ?? ""
            lines.append("[\(index + 1)] \(result.title)\(date)")
            lines.append(String(result.snippet.prefix(600)))
            lines.append("")
        }
        lines.append("When results disagree, the newest one is correct: older ones may describe something still in progress that has since finished.")
        lines.append("Answer the question below from these results, in one to three sentences.")
        lines.append("No citation markers and no notes about sources. If they don't answer it, say so in one sentence.")
        return lines.joined(separator: "\n")
    }
}
