import Foundation

enum SearchProvider: String, CaseIterable, Identifiable {
    case tavily, firecrawl, you

    var id: Self { self }

    var label: String {
        switch self {
        case .tavily: "Tavily"
        case .firecrawl: "Firecrawl"
        case .you: "You.com"
        }
    }

    var keyStorage: String {
        switch self {
        case .tavily: WebSearch.tavilyKeyKey
        case .firecrawl: WebSearch.firecrawlKeyKey
        case .you: WebSearch.youKeyKey
        }
    }

    var signupURL: URL? {
        switch self {
        case .tavily: URL(string: "https://app.tavily.com")
        case .firecrawl: URL(string: "https://www.firecrawl.dev/app/api-keys")
        case .you: URL(string: "https://you.com/platform")
        }
    }
}

/// What a search gives back: the results, plus Tavily's own short answer when it has one.
struct SearchOutcome: Sendable {
    var results: [SearchResult]
    var summary: String?
    /// The engine's plan for the question ("fact", "recipe", "upcoming"…).
    var plan: String = "fact"
    /// Why nothing came back (no key, out of searches), when nothing did.
    var error: String?
}

/// One web result handed to the model and listed under the reply.
struct SearchResult: Codable, Hashable, Sendable {
    var title: String
    var url: String
    var snippet: String
    var date: String?
    /// Page text, fetched only when the question names a website.
    var content: String?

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

/// Web search before answering, with Tavily, Firecrawl or You.com (chosen in Settings). What to
/// search, in what order and how to rank it is decided by the engine (Engine.swift, mac/engine.js);
/// this only carries out its steps.
enum WebSearch {
    static let autoKey = "searchAuto"
    static let alwaysKey = "searchAlways"
    static let providerKey = "searchProvider"
    static let tavilyKeyKey = "tavilyKey"
    static let firecrawlKeyKey = "firecrawlKey"
    static let youKeyKey = "youKey"

    static var provider: SearchProvider {
        SearchProvider(rawValue: UserDefaults.standard.string(forKey: providerKey) ?? "") ?? .tavily
    }

    /// On unless turned off in Settings.
    static var autoEnabled: Bool {
        UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true
    }

    /// On (the default): every question checks the web, except writing and small talk.
    /// Off: only questions that look like they need current info.
    static var alwaysEnabled: Bool {
        UserDefaults.standard.object(forKey: alwaysKey) as? Bool ?? true
    }

    static func key(for provider: SearchProvider) -> String {
        (UserDefaults.standard.string(forKey: provider.keyStorage) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs the engine's search for `question`, one step at a time: searches (several at once when
    /// the engine asks for several), quick model calls and page reads, until the engine says done.
    static func run(question: String, research: Bool, away: Bool,
                    progress: @escaping @MainActor @Sendable (String) -> Void) async -> SearchOutcome {
        // The same question again soon: the results from a moment ago (no search, no credits).
        let memory = research ? nil : Engine.shared.cacheInfo(question: question)
        if let memory, let kept = await Remembered.shared.recall(memory.key) { return kept }
        let outcome = await runSteps(question: question, research: research, away: away, progress: progress)
        if let memory, !outcome.results.isEmpty {
            await Remembered.shared.keep(memory.key, outcome, for: memory.seconds)
        }
        return outcome
    }

    /// Searches kept for as long as the engine says they stay fresh.
    private actor Remembered {
        static let shared = Remembered()
        private var kept: [String: (outcome: SearchOutcome, until: Date)] = [:]

        func recall(_ key: String) -> SearchOutcome? {
            guard let hit = kept[key], hit.until > Date() else {
                kept[key] = nil
                return nil
            }
            return hit.outcome
        }

        func keep(_ key: String, _ outcome: SearchOutcome, for seconds: Double) {
            if kept.count > 100 { kept = kept.filter { $0.value.until > Date() } }
            kept[key] = (outcome, Date().addingTimeInterval(seconds))
        }
    }

    private static func runSteps(question: String, research: Bool, away: Bool,
                                 progress: @escaping @MainActor @Sendable (String) -> Void) async -> SearchOutcome {
        guard var state = Engine.shared.searchStart(question: question, research: research) else {
            return SearchOutcome(results: [], summary: nil, error: "The search engine didn't load.")
        }
        struct CallResult: Encodable, Sendable {
            let tag: String
            var results: [SearchResult]?
            var summary: String?
            var error: String?
        }
        func json(_ value: some Encodable) -> String {
            (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        }
        for _ in 0..<20 {
            guard !Task.isCancelled, let step = Engine.step(of: state) else { break }
            if step.kind == "done" {
                let outcome = step.outcome
                return SearchOutcome(results: outcome?.results ?? [], summary: outcome?.summary,
                                     plan: outcome?.plan ?? "fact", error: outcome?.error)
            }
            if let activity = step.activity { await progress(activity) }
            var result = "null"
            switch step.kind {
            case "search":
                let calls = step.calls ?? []
                let done = await withTaskGroup(of: (Int, CallResult).self) { group in
                    for (index, call) in calls.enumerated() {
                        group.addTask {
                            do {
                                let found = try await searchWithFallback(
                                    call.query, news: call.opts.news ?? false, site: call.opts.site,
                                    page: call.opts.page ?? false, recent: call.opts.recent, sites: call.opts.sites
                                )
                                return (index, CallResult(tag: call.tag, results: found.results, summary: found.summary))
                            } catch {
                                return (index, CallResult(tag: call.tag, error: error.localizedDescription))
                            }
                        }
                    }
                    var all: [(Int, CallResult)] = []
                    for await item in group { all.append(item) }
                    return all.sorted { $0.0 < $1.0 }.map(\.1)
                }
                result = json(done)
            case "complete":
                let reply = await LlamaClient.complete(
                    system: step.system ?? "", user: step.user ?? "", maxTokens: step.maxTokens ?? 24, away: away
                )
                result = json(reply)
            case "read":
                result = json(await readPage(step.url ?? ""))
            default:
                break
            }
            guard let next = Engine.shared.searchNext(state: state, result: result) else { break }
            state = next
        }
        return SearchOutcome(results: [], summary: nil)
    }

    /// One page in full (Tavily extract, else Firecrawl scrape).
    private static func readPage(_ link: String) async -> String? {
        struct TavilyBody: Encodable { let urls: [String]; var format = "markdown" }
        struct TavilyResponse: Decodable { struct Item: Decodable { let raw_content: String? }; let results: [Item]? }
        struct FirecrawlBody: Encodable { let url: String; var formats = ["markdown"] }
        struct FirecrawlResponse: Decodable { struct Page: Decodable { let markdown: String? }; let data: Page? }
        func request(_ address: String, key: String, body: some Encodable) throws -> URLRequest {
            guard let url = URL(string: address) else { throw WebSearchError.http(0) }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONEncoder().encode(body)
            return request
        }
        let tavilyKey = key(for: .tavily)
        if !tavilyKey.isEmpty,
           let data = try? await send(request("https://api.tavily.com/extract", key: tavilyKey, body: TavilyBody(urls: [link]))),
           let text = (try? JSONDecoder().decode(TavilyResponse.self, from: data))?.results?.first?.raw_content, !text.isEmpty {
            return text
        }
        let firecrawlKey = key(for: .firecrawl)
        if !firecrawlKey.isEmpty,
           let data = try? await send(request("https://api.firecrawl.dev/v2/scrape", key: firecrawlKey, body: FirecrawlBody(url: link))),
           let text = (try? JSONDecoder().decode(FirecrawlResponse.self, from: data))?.data?.markdown, !text.isEmpty {
            return text
        }
        return nil
    }

    /// The chosen provider first; if it fails (out of searches, bad key), each other provider
    /// that has a key, in the order Tavily, Firecrawl, You.com.
    private static func searchWithFallback(_ query: String, news: Bool, site: String?, page: Bool, recent: String? = nil, sites: [String]? = nil) async throws -> SearchOutcome {
        let order = [provider] + SearchProvider.allCases.filter { $0 != provider && !key(for: $0).isEmpty }
        var lastError: Error = WebSearchError.noKey(provider)
        for candidate in order {
            do {
                return try await search(query, news: news, site: site, sites: sites, page: page, recent: recent, with: candidate)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func search(_ query: String, news: Bool, site: String?, sites: [String]?, page: Bool, recent: String?, with provider: SearchProvider) async throws -> SearchOutcome {
        // One site asked for, or a list of trusted sites to stay within.
        let domains = site.map { [$0] } ?? sites
        let key = key(for: provider)
        guard !key.isEmpty else { throw WebSearchError.noKey(provider) }
        let trimmed = String(query.prefix(380))
        switch provider {
        case .tavily: return try await tavily(trimmed, news: news, domains: domains, page: page, recent: recent, key: key)
        case .firecrawl: return SearchOutcome(results: try await firecrawl(trimmed, news: news, domains: domains, page: page, recent: recent, key: key), summary: nil)
        case .you: return SearchOutcome(results: try await you(trimmed, domains: domains, page: page, recent: recent, key: key), summary: nil)
        }
    }

    // POST https://api.tavily.com/search
    private static func tavily(_ query: String, news: Bool, domains: [String]?, page: Bool, recent: String?, key: String) async throws -> SearchOutcome {
        struct Body: Encodable {
            let query: String
            let topic: String
            var max_results = 8
            var search_depth = "basic"
            var include_answer = "basic"
            var include_published_date = true
            var include_domains: [String]?
            var include_raw_content: String?
            var time_range: String?
        }
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String?
                let content: String?
                let published_date: String?
                let raw_content: String?
            }

            let results: [Item]?
            let answer: String?
        }

        guard let url = URL(string: "https://api.tavily.com/search") else { return SearchOutcome(results: []) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var body = Body(query: query, topic: news ? "news" : "general")
        body.include_domains = domains
        body.time_range = recent
        if page {
            body.max_results = 4
            body.include_raw_content = "markdown"
        }
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        let results: [SearchResult] = (response.results ?? []).compactMap { item in
            guard let link = item.url else { return nil }
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: item.content ?? "", date: item.published_date, content: item.raw_content
            )
        }
        let summary = response.answer?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SearchOutcome(results: results, summary: summary?.isEmpty == false ? summary : nil)
    }

    // POST https://api.firecrawl.dev/v2/search
    // Web results carry `description`; news results carry `snippet` and `date` (e.g. "2 days ago").
    private static func firecrawl(_ query: String, news: Bool, domains: [String]?, page: Bool, recent: String?, key: String) async throws -> [SearchResult] {
        struct Format: Encodable { var type = "markdown" }
        struct Scrape: Encodable { var formats = [Format()] }
        struct Body: Encodable {
            let query: String
            let sources: [String]
            var limit = 6
            var country = "US"
            var includeDomains: [String]?
            var scrapeOptions: Scrape?
            var tbs: String?
        }
        struct Response: Decodable {
            struct Item: Decodable {
                let url: String?
                let title: String?
                let description: String?
                let snippet: String?
                let date: String?
                let markdown: String?
            }
            struct Results: Decodable {
                let web: [Item]?
                let news: [Item]?
            }

            let data: Results?
        }

        guard let url = URL(string: "https://api.firecrawl.dev/v2/search") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var body = Body(query: query, sources: news ? ["news", "web"] : ["web"])
        body.includeDomains = domains
        if let recent { body.tbs = recent == "week" ? "qdr:w" : "qdr:m" }
        if page {
            // Each scraped page costs extra credits, so only the top two.
            body.limit = 2
            body.scrapeOptions = Scrape()
        }
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        let items = (response.data?.news ?? []) + (response.data?.web ?? [])
        return items.compactMap { item in
            guard let link = item.url else { return nil }
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: item.snippet ?? item.description ?? "", date: item.date, content: item.markdown
            )
        }
    }

    // POST https://ydc-index.io/v1/search (header X-API-Key). Checked against You.com's docs:
    // results.web[] has url, title, description, page_age; page text comes back under `contents`
    // when `extraction` is asked for. Older responses had `snippets`, so both are read.
    private static func you(_ query: String, domains: [String]?, page: Bool, recent: String?, key: String) async throws -> [SearchResult] {
        struct Extraction: Encodable { let extraction_mode: String }
        struct Body: Encodable {
            let query: String
            var count = 6
            var include_domains: [String]?
            var extraction: Extraction?
            var freshness: String?
        }
        struct Response: Decodable {
            struct Results: Decodable {
                struct Item: Decodable {
                    struct Contents: Decodable {
                        let highlights: [String]?
                        let markdown: String?
                        let full_page: String?
                        let text: String?
                    }

                    let url: String?
                    let title: String?
                    let description: String?
                    let snippets: [String]?
                    let page_age: String?
                    let contents: Contents?
                }

                let web: [Item]?
                let news: [Item]?
            }

            let results: Results?
        }

        guard let url = URL(string: "https://ydc-index.io/v1/search") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: page ? 30 : 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        var body = Body(query: query, extraction: Extraction(extraction_mode: page ? "full_page" : "highlights"))
        body.include_domains = domains
        body.freshness = recent
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        let response = try JSONDecoder().decode(Response.self, from: data)
        let items = (response.results?.news ?? []) + (response.results?.web ?? [])
        return items.prefix(8).compactMap { item in
            guard let link = item.url else { return nil }
            let highlights = item.contents?.highlights ?? item.snippets ?? []
            let text = ([item.description ?? ""] + highlights).filter { !$0.isEmpty }
            let full = item.contents?.markdown ?? item.contents?.full_page ?? item.contents?.text
            return SearchResult(
                title: item.title ?? link, url: link,
                snippet: text.joined(separator: " "), date: item.page_age, content: full
            )
        }
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw WebSearchError.http(code) }
        return data
    }
}
