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
    /// The plan the search followed.
    var plan: SearchPlan.Kind = .fact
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

/// Web search before answering, with Tavily, Firecrawl or You.com (chosen in Settings).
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

    /// Searches the way a person would: a short rewritten query, news mode for breaking topics,
    /// a second try from another angle when the first comes back thin, then the results ranked by
    /// the sources the question trusts (SourceTrust, the same rules as the Mac brain).
    static func search(question: String, away: Bool) async throws -> SearchOutcome {
        let site = SearchDecision.site(in: question)
        // A short, plain question is already a good query: skip the model's rewrite (saves 3-5 s).
        let words = question.split(whereSeparator: \.isWhitespace).count
        let plain = words <= 8 && !question.contains("Follow-up:")
        let evergreen = SearchDecision.isTimeless(question)
        func shaped(_ text: String) -> String {
            evergreen ? text.trimmingCharacters(in: CharacterSet(charactersIn: "?!.")) : freshQuery(text)
        }
        var query = plain
            ? shaped(question)
            : await LlamaClient.searchQuery(for: question, away: away) ?? shaped(question)
        if let site {
            // The site goes in as a filter, so keep it out of the words.
            query = query.replacingOccurrences(of: site, with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespaces)
        }
        // Something nearby ("near me", "open now"): add the city from Memory.
        let city = Memory.city
        if !city.isEmpty, SearchDecision.wantsLocal(question), !query.lowercased().contains(city.lowercased()) {
            query = query.replacingOccurrences(of: #"(?i)\b(near me|nearby|around me)\b"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces) + " " + city
        }
        let news = site == nil && SearchDecision.isBreaking(question)
        let page = site != nil || SearchDecision.wantsPage(question) || SearchDecision.wantsArticles(question)
        let plan = SearchPlan.forQuestion(question)
        var outcome = try await searchWithFallback(query, news: news, site: site, page: page)
        if outcome.results.isEmpty, site != nil, let more = try? await searchWithFallback(query, news: false, site: nil, page: page) {
            outcome = more
        }
        // Opinions and reviews: also read what people say on Reddit, the way Claude would.
        let opinions = site == nil && SearchDecision.wantsOpinions(question)
        if opinions, let forum = try? await searchWithFallback(query, news: false, site: "reddit.com", page: false) {
            var seen = Set(outcome.results.map(\.url))
            let threads = forum.results.filter { seen.insert($0.url).inserted }.prefix(2)
            // Ranking puts them right after the reviewers.
            outcome.results += Array(threads)
        }
        if site == nil, outcome.results.count < 3, let more = try? await searchWithFallback(shaped(question), news: false, site: nil, page: page) {
            var seen = Set(outcome.results.map(\.url))
            outcome.results += more.results.filter { seen.insert($0.url).inserted }
            outcome.summary = outcome.summary ?? more.summary
        }
        // Still almost nothing: try the question's own words (the rewrite may have missed).
        if outcome.results.count < 2 {
            let words = question.replacingOccurrences(of: #"(?m)^Follow-up:.*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?!.")))
            if let retry = try? await searchWithFallback(words, news: false, site: site, page: page) {
                var seen = Set(outcome.results.map(\.url))
                outcome.results += retry.results.filter { seen.insert($0.url).inserted }
                outcome.summary = outcome.summary ?? retry.summary
            }
        }
        // Freshness check: a question about now whose best results are over a month old (or
        // undated) gets one more search limited to the past month; those results go first.
        let asksAboutPast = question.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) != nil
            && !question.contains(String(Calendar.current.component(.year, from: Date())))
        let newest = outcome.results.compactMap { parseDate($0.date) }.max()
        let stale = newest.map { Date().timeIntervalSince($0) > 30 * 24 * 3600 } ?? true
        if site == nil, !evergreen, !asksAboutPast, stale, news || SearchDecision.wantsArticles(question),
           let recent = try? await searchWithFallback(query, news: true, site: nil, page: page, recent: "month") {
            var seen = Set(recent.results.map(\.url))
            outcome.results = recent.results + outcome.results.filter { seen.insert($0.url).inserted }
            outcome.summary = recent.summary ?? outcome.summary
        }
        // Asked for a site: keep that site's order. Otherwise rank by the sources the question trusts.
        if site == nil { outcome.results = SourceTrust.ranked(outcome.results, plan: plan, question: question) }
        // Nothing trusted near the top for a fact-like question: once more, on trusted sites only.
        if site == nil, plan.verify, !outcome.results.prefix(4).contains(where: { SourceTrust.kind(of: $0.url).trusted }),
           let sure = try? await searchWithFallback(query, news: false, site: nil, page: page, sites: SourceTrust.trustedSites) {
            var seen = Set(sure.results.map(\.url))
            outcome.results = sure.results + outcome.results.filter { seen.insert($0.url).inserted }
            outcome.summary = outcome.summary ?? sure.summary
            outcome.results = SourceTrust.ranked(outcome.results, plan: plan, question: question)
        }
        outcome.results = diversified(SourceTrust.deduped(outcome.results))
        outcome.plan = plan.kind
        return await refine(outcome, question: question, query: query, plan: plan, away: away)
    }

    // How every answer is written (the brain has the same lines; check-parity.js keeps them identical).
    // parity:ANSWER_STYLE
    static let answerStyle = "Answer like a knowledgeable friend, in plain words. Put the answer itself in the first sentence. Then give the reason with two or three real specifics (numbers, places, names). If it helps, add one short line on the runner-up or other context. If something about the user (like where they live) makes it useful, end with a short practical tip for them; otherwise skip it. Short paragraphs, no hype words (hands down, undisputed, game changer), no preamble, and no closing questions or caveats unless they matter. A simple fact can be one sentence."
    // parity:UPCOMING_RULE
    /// Added for "what's next" questions, so an answer never gives a date that has passed.
    static let upcomingRule = "The question asks what comes next. Give the next date or event that has not happened yet, with its date. If the results only show dates that have already passed, say when it last happened and that the next one is not announced yet."
    // parity:ANSWER_LENGTH
    static let answerLength = "Answer the question below from these results in that style: a simple fact in a sentence or two, anything else in at most three short paragraphs."

    // MARK: Check before answering (the same as the Mac brain's refine)

    // parity:ASSESS_RULES
    static let assessRules = "You check web search results before a question is answered. Decide if the results contain the specific facts the question needs: every part of it, with the actual name, number or date. Reply with exactly one line. ENOUGH if they do. READ n if result n probably has the answer on its page but the preview cuts it off. SEARCH followed by a new 2 to 8 word web search for what is missing. If the results point to different answers, search for the detail that decides between them. Use different words from the searches already tried."

    /// Cheap check (no model): the top results mention what the question is about, a trusted source
    /// is among them, and there's a summary or the question is short. Then the first search is enough.
    static func looksCovered(_ question: String, _ results: [SearchResult], summary: String?) -> Bool {
        let top = results.prefix(3)
        guard !top.isEmpty else { return false }
        let keys = SourceTrust.keyWords(question)
        let text = " " + SourceTrust.words(top.map { "\($0.title) \($0.snippet)" }.joined(separator: " ") + " " + (summary ?? ""))
            .map(SourceTrust.stem).joined(separator: " ")
        let coverage = keys.isEmpty ? 1 : Double(keys.filter { text.contains(" " + $0) }.count) / Double(keys.count)
        let short = question.split(whereSeparator: \.isWhitespace).count <= 8
        return coverage >= 0.75 && top.contains { SourceTrust.kind(of: $0.url).trusted } && (summary != nil || short)
    }

    enum Verdict: Equatable { case enough, read(Int), search(String) }

    static func parseVerdict(_ reply: String?, count: Int) -> Verdict {
        let cleaned = (reply ?? "").replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let line = (cleaned.components(separatedBy: .newlines).first ?? "").trimmingCharacters(in: .whitespaces)
        if let match = line.range(of: #"(?i)^READ\s*\[?\d"#, options: .regularExpression),
           let digit = line[match].last?.wholeNumberValue, digit >= 1, digit <= count {
            return .read(digit - 1)
        }
        if let match = line.range(of: #"(?i)^SEARCH[:\s]+"#, options: .regularExpression) {
            let words = String(line[match.upperBound...]).replacingOccurrences(of: #"["'`]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if words.count >= 3 { return .search(String(words.prefix(100))) }
        }
        return .enough
    }

    /// After the first search, the fast model reads the previews and decides: enough, read one page
    /// in full, or search again for what's missing. At most two extra rounds, only for fact-like
    /// questions, and only when the cheap check says the results may fall short.
    static func refine(_ first: SearchOutcome, question: String, query: String, plan: SearchPlan, away: Bool) async -> SearchOutcome {
        guard plan.verify, !first.results.isEmpty, !looksCovered(question, first.results, summary: first.summary) else { return first }
        var outcome = first
        var tried = [query]
        let started = Date()
        for _ in 0..<2 where Date().timeIntervalSince(started) < 20 {
            var lines = [
                "Today is \(Date().formatted(date: .long, time: .omitted)).",
                "Question: \(question.replacingOccurrences(of: #"\n+Follow-up:\s*"#, with: " ", options: .regularExpression))",
                "Searches tried: \(tried.joined(separator: "; "))",
            ]
            if let summary = outcome.summary { lines.append("Summary: \(summary.prefix(200))") }
            lines.append("Results:")
            for (index, result) in outcome.results.prefix(5).enumerated() {
                let date = result.date.map { ", \($0)" } ?? ""
                lines.append("[\(index + 1)] \(result.title) (\(result.host), \(SourceTrust.kind(of: result.url))\(date)): \(result.snippet.prefix(180))")
            }
            let reply = await LlamaClient.complete(system: assessRules, user: lines.joined(separator: "\n"), maxTokens: 24, away: away)
            switch parseVerdict(reply, count: min(outcome.results.count, 5)) {
            case .enough:
                return outcome
            case let .read(index):
                var pick = outcome.results[index]
                guard (pick.content?.count ?? 0) <= 400, let text = await readPage(pick.url) else { return outcome }
                pick.content = text
                outcome.results.remove(at: index)
                outcome.results.insert(pick, at: 0)
                return outcome
            case let .search(words):
                guard !tried.contains(where: { $0.caseInsensitiveCompare(words) == .orderedSame }) else { return outcome }
                tried.append(words)
                guard let more = try? await searchWithFallback(plan.byDate || plan.kind == .fact ? freshQuery(words) : words,
                                                               news: plan.byDate, site: nil, page: false) else { return outcome }
                var seen = Set(outcome.results.map(\.url))
                let fresh = more.results.filter { seen.insert($0.url).inserted }
                guard !fresh.isEmpty else { return outcome }
                outcome.results = diversified(SourceTrust.deduped(
                    SourceTrust.ranked(fresh + outcome.results, plan: plan, question: question + " " + words)))
                outcome.summary = outcome.summary ?? more.summary
            }
        }
        return outcome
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

    // MARK: Ranking

    /// Content farms and homework sites: dropped.
    private static let farms = [
        "answers.com", "ask.com", "ehow.com", "reference.com", "thenewsglory.com", "newsbreak.com",
        "pinterest.com", "scribd.com", "coursehero.com", "chegg.com", "brainly.com",
    ]

    /// At most two results per site, so one site can't make up the whole answer; farms out.
    static func diversified(_ results: [SearchResult]) -> [SearchResult] {
        var perHost: [String: Int] = [:]
        return results.filter { result in
            let host = result.host
            if farms.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return false }
            perHost[host, default: 0] += 1
            return perHost[host, default: 0] <= 2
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

    /// Searches lean on what's newest: "last night" / "yesterday" / "today" become the actual date,
    /// and a question with no year gets "as of <month year>" added.
    static func freshQuery(_ query: String) -> String {
        let calendar = Calendar.current
        let now = Date()
        // Before 5 a.m., "today" still means the day that just ended.
        let today = calendar.component(.hour, from: now) < 5 ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        func day(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).day().year()) }
        var query = query.replacingOccurrences(of: "’", with: "'")
        for (pattern, date) in [
            (#"(?i)\blast night'?s?\b|\byesterday'?s?\b"#, calendar.component(.hour, from: now) < 5 ? today : yesterday),
            (#"(?i)\btonight'?s?\b|\btoday'?s?\b"#, today),
        ] {
            query = query.replacingOccurrences(of: pattern, with: day(date), options: .regularExpression)
        }
        let hasYear = query.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) != nil
        guard !hasYear else { return query }
        return "\(query) (as of \(now.formatted(.dateTime.month(.wide).year())))"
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

    /// Page text without links, images, menus and other short scraps, starting near the
    /// ingredients or steps when the page has them, cut to about 3,000 characters.
    static func cleanPage(_ text: String, limit: Int = 3000) -> String {
        var page = text
        for (pattern, replacement) in [
            (#"!\[[^\]]*\]\([^)]*\)"#, ""),          // images
            (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),         // links -> their text
            (#"https?://\S+"#, ""),                    // bare URLs
            (#"<[^>]+>"#, ""),                          // stray HTML
        ] {
            page = page.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        let lines = page.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard !line.isEmpty else { return false }
                // Menu items and buttons are a word or two; keep short lines that look like
                // ingredients or numbered steps (they have a digit or start a list).
                let words = line.split(separator: " ").count
                return words >= 4 || line.rangeOfCharacter(from: .decimalDigits) != nil || line.hasPrefix("#")
            }
        var joined = lines.joined(separator: "\n")
        if let start = joined.range(of: "ingredient", options: .caseInsensitive)
            ?? joined.range(of: "instructions", options: .caseInsensitive)
            ?? joined.range(of: "step 1", options: .caseInsensitive) {
            let back = joined.index(start.lowerBound, offsetBy: -200, limitedBy: joined.startIndex) ?? joined.startIndex
            joined = String(joined[back...])
        }
        return String(joined.prefix(max(limit, 500)))
    }

    /// The block put in front of the user's question when a search ran.
    static func context(for results: [SearchResult], summary: String?, upcoming: Bool = false, detailed: Bool = false) -> String {
        var lines = [
            "Web search results (they are newer than your training data: trust them over what you remember):",
            "",
        ]
        if let summary {
            lines.append("Search summary: \(summary)")
            lines.append("")
        }
        lines.append("Results are listed most trusted first. Each one is labeled with the kind of source it is.")
        lines.append("")
        // Fewer, shorter results read faster. When pages were fetched, only the best one is sent
        // in full (cleaned of links, images and menus); the rest stay as short snippets.
        let config = RemoteConfig.current
        let count = min(max(config.maxResults ?? 5, 1), 8)
        // The first two results with page text are read in full (articles for why/how questions,
        // the recipe or scoreboard page otherwise).
        let pages = Array(results.prefix(count).enumerated()
            .filter { ($0.element.content?.count ?? 0) > 400 }.map(\.offset).prefix(2))
        let pageLimit = pages.count > 1 ? min(config.pageChars ?? 3000, 2500) : (config.pageChars ?? 3000)
        for (index, result) in results.prefix(count).enumerated() {
            let date = result.date.map { ", published \($0)" } ?? ""
            lines.append("[\(index + 1)] \(result.title) (\(result.host) · \(SourceTrust.kind(of: result.url).label)\(date))")
            if pages.contains(index), let content = result.content {
                lines.append(cleanPage(content, limit: pageLimit))
            } else {
                lines.append(String(result.snippet.prefix(config.snippetChars ?? 400)))
            }
            lines.append("")
        }
        lines.append("Facts (numbers, rankings, records, dates, who/what/where) come from official, reference and news sources. Forum posts are people's opinions: use them only for opinions and experiences, say so when you do (\"people on Reddit say…\"), and never state a forum claim as fact. If only forum posts mention a fact, say it's what people are saying, not confirmed.")
        lines.append("Go with what the newest reliable sources agree on. When results disagree, the newest one is usually correct: older ones may describe something still in progress that has since finished.")
        lines.append("If reliable sources genuinely disagree on something that matters to the answer, say so in one short sentence, naming the sources (e.g. \"ESPN says X; newer reports say Y\").")
        lines.append(detailed
            ? "Answer the question below from these results in full detail: the important specifics, organized clearly."
            : answerLength)
        lines.append("If it asks for scores or results: list every game you find, one per line (winner first with the score), not just one.")
        lines.append("If it asks for a recipe, steps or instructions: pick the single best result that has the full page text and give its complete recipe or steps (ingredients with amounts, then numbered steps). Don't summarize or compare several options.")
        lines += RemoteConfig.current.answerRules ?? []
        lines.append("No citation markers. Never mention \"search results\" or \"the provided sources\": just answer. If they don't answer it, say in one sentence that you couldn't find it, and what you did find if it's close.")
        if upcoming { lines.append("\(upcomingRule) Today is \(Date().formatted(date: .long, time: .omitted)).") }
        return lines.joined(separator: "\n")
    }
}
