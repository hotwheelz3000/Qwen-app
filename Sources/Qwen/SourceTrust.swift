import Foundation

/// Source trust, the same rules as the Mac brain (mac/brain.js "Source trust"), for when the app
/// searches by itself. scripts/check-parity.js fails the build if these lists drift from the brain's.
///
/// Every result gets a kind, and every kind of question says which kinds it trusts:
///   official    governments, schools, agencies, leagues and teams, the company itself
///   reference   encyclopedias and medical / science references
///   news        established newsrooms
///   specialist  sites that test, review or publish in one field (RTINGS, Eater, Allrecipes, ESPN…)
///   web         everything else
///   forum       Reddit, Quora, social posts: people's opinions, never proof of a fact
enum SourceKind: Int, Comparable {
    case official, reference, news, specialist, web, forum

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The label the model sees next to each result.
    var label: String {
        switch self {
        case .forum: "forum post: personal opinion"
        case .web: "website"
        default: "\(self) source"
        }
    }

    var trusted: Bool { self == .official || self == .reference || self == .news }
}

/// One plan per kind of question (the brain's playbook, as far as the app's own search goes).
struct SearchPlan {
    enum Kind: String { case site, recipe, local, event, product, explain, fact }
    enum Forums { case never, last, mix }

    let kind: Kind
    /// The kinds of source this question believes, most trusted first.
    let trust: [SourceKind]
    let forums: Forums
    /// If nothing trusted comes back, search once more on trusted sites only.
    let verify: Bool
    /// Newest first among trusted sources (news-like questions).
    let byDate: Bool

    static func forQuestion(_ question: String) -> SearchPlan {
        if SearchDecision.site(in: question) != nil {
            return SearchPlan(kind: .site, trust: [.official, .reference, .news, .specialist, .web, .forum], forums: .mix, verify: false, byDate: false)
        }
        if SearchDecision.wantsPage(question), !SearchDecision.isBreaking(question) {
            return SearchPlan(kind: .recipe, trust: [.specialist, .web, .reference, .news, .official], forums: .last, verify: false, byDate: false)
        }
        if SearchDecision.wantsLocal(question) {
            return SearchPlan(kind: .local, trust: [.official, .specialist, .news, .web, .reference], forums: .last, verify: false, byDate: false)
        }
        if SearchDecision.wantsArticles(question) || SearchDecision.isBreaking(question) {
            return SearchPlan(kind: .event, trust: [.news, .official, .reference, .specialist, .web], forums: .last, verify: true, byDate: true)
        }
        if SearchDecision.wantsOpinions(question) {
            return SearchPlan(kind: .product, trust: [.specialist, .forum, .reference, .news, .official, .web], forums: .mix, verify: false, byDate: false)
        }
        if question.trimmingCharacters(in: .whitespaces)
            .range(of: #"(?i)^(how (do|does|can|should|to)|what is (a|an)|what are|define|explain)\b"#, options: .regularExpression) != nil {
            return SearchPlan(kind: .explain, trust: [.reference, .official, .specialist, .news, .web], forums: .last, verify: true, byDate: false)
        }
        return SearchPlan(kind: .fact, trust: [.official, .reference, .news, .specialist, .web], forums: .never, verify: true, byDate: false)
    }
}

enum SourceTrust {
    // parity:OFFICIAL
    static let official = ["who.int", "un.org", "europa.eu", "nba.com", "nfl.com", "mlb.com", "nhl.com", "wnba.com",
        "mlssoccer.com", "premierleague.com", "formula1.com", "ufc.com", "apple.com", "support.apple.com", "google.com",
        "microsoft.com", "samsung.com", "amazon.com", "irs.gov", "fda.gov", "nasa.gov", "noaa.gov", "weather.gov",
        "census.gov", "usda.gov", "cdc.gov", "nih.gov", "gc.ca", "gov.uk", "canada.ca", "nps.gov", "faa.gov", "dmv.ca.gov",
        "lacity.gov", "lacounty.gov", "metro.net", "ucanr.edu", "fao.org", "worldbank.org", "imf.org", "oecd.org",
        "olympics.com", "fifa.com", "uefa.com", "grammy.com", "oscars.org", "emmys.com"]
    // parity:REFERENCE
    static let reference = ["wikipedia.org", "britannica.com", "mayoclinic.org", "clevelandclinic.org", "webmd.com",
        "medlineplus.gov", "healthline.com", "hopkinsmedicine.org", "nature.com", "science.org", "sciencedirect.com",
        "nationalgeographic.com", "smithsonianmag.com", "investopedia.com", "merriam-webster.com", "dictionary.com",
        "history.com", "khanacademy.org", "worldatlas.com", "statista.com", "ourworldindata.org", "pewresearch.org",
        "almanac.com", "extension.org", "imdb.com", "baseball-reference.com", "basketball-reference.com",
        "pro-football-reference.com", "hockey-reference.com", "fbref.com", "timeanddate.com"]
    // parity:NEWS
    static let news = ["apnews.com", "reuters.com", "bbc.com", "bbc.co.uk", "npr.org", "nytimes.com", "wsj.com",
        "washingtonpost.com", "theguardian.com", "bloomberg.com", "cnbc.com", "cnn.com", "nbcnews.com", "cbsnews.com",
        "abcnews.go.com", "abcnews.com", "latimes.com", "laist.com", "ktla.com", "nbclosangeles.com", "abc7.com",
        "sfgate.com", "sfchronicle.com", "usatoday.com", "axios.com", "politico.com", "pbs.org", "time.com",
        "theatlantic.com", "newsweek.com", "foxnews.com", "foxla.com", "dailynews.com", "ocregister.com", "sandiegouniontribune.com",
        "forbes.com", "businessinsider.com", "ft.com", "economist.com", "aljazeera.com", "theathletic.com", "nytimes.com"]
    // parity:SPECIALIST
    static let specialist = ["espn.com", "cbssports.com", "si.com", "bleacherreport.com", "yahoo.com/sports",
        "theverge.com", "techcrunch.com", "arstechnica.com", "engadget.com", "9to5mac.com", "macrumors.com", "cnet.com",
        "tomsguide.com", "wired.com", "pcmag.com", "rtings.com", "consumerreports.org", "wirecutter.com", "nytimes.com/wirecutter",
        "eater.com", "theinfatuation.com", "michelin.com", "guide.michelin.com", "allrecipes.com", "seriouseats.com",
        "foodnetwork.com", "bonappetit.com", "epicurious.com", "simplyrecipes.com", "budgetbytes.com", "tasteofhome.com",
        "kingarthurbaking.com", "cooking.nytimes.com", "bbcgoodfood.com", "tastingtable.com", "variety.com",
        "hollywoodreporter.com", "deadline.com", "billboard.com", "rollingstone.com", "pitchfork.com", "stereogum.com",
        "rottentomatoes.com", "metacritic.com", "ign.com", "gamespot.com", "polygon.com", "kotaku.com", "stackoverflow.com",
        "github.com", "developer.apple.com", "mozilla.org", "gardeningknowhow.com", "thespruce.com", "bhg.com",
        "thepointsguy.com", "nerdwallet.com", "bankrate.com", "edmunds.com", "kbb.com", "caranddriver.com", "motortrend.com",
        "lonelyplanet.com", "tripadvisor.com", "cntraveler.com", "yelp.com", "goodreads.com", "letterboxd.com", "genius.com"]
    // parity:FORUM
    static let forum = ["reddit.com", "quora.com", "x.com", "twitter.com", "facebook.com", "instagram.com", "tiktok.com",
        "threads.net", "pinterest.com", "youtube.com", "medium.com", "vocal.media", "substack.com", "tumblr.com",
        "answers.yahoo.com", "stackexchange.com", "discord.com", "linkedin.com", "nextdoor.com", "fandom.com"]
    // parity:TRUSTED_SITES
    /// Sites the trusted-only search is limited to.
    static let trustedSites = ["wikipedia.org", "britannica.com", "usda.gov", "cdc.gov", "nih.gov", "noaa.gov", "census.gov",
        "nasa.gov", "ca.gov", "apnews.com", "reuters.com", "npr.org", "bbc.com", "nytimes.com", "latimes.com",
        "mayoclinic.org", "nationalgeographic.com", "ucanr.edu", "extension.org", "statista.com", "pbs.org"]

    private static func onList(_ list: [String], host: String, path: String) -> Bool {
        list.contains { entry in
            let parts = entry.split(separator: "/", maxSplits: 1).map(String.init)
            let domain = parts[0]
            let prefix = parts.count > 1 ? "/" + parts[1] : ""
            return (host == domain || host.hasSuffix("." + domain)) && (prefix.isEmpty || path.hasPrefix(prefix))
        }
    }

    /// What kind of source a link is.
    static func kind(of url: String) -> SourceKind {
        guard let parsed = URL(string: url), let raw = parsed.host() else { return .web }
        let host = raw.lowercased().replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        let path = parsed.path().lowercased()
        if onList(forum, host: host, path: path) { return .forum }
        if host.range(of: #"\.(gov|mil)$|\.gov\.[a-z]{2}$"#, options: .regularExpression) != nil
            || onList(official, host: host, path: path) { return .official }
        if onList(reference, host: host, path: path) { return .reference }
        if onList(specialist, host: host, path: path) { return .specialist }
        if onList(news, host: host, path: path) { return .news }
        if host.range(of: #"\.edu$|\.ac\.[a-z]{2}$"#, options: .regularExpression) != nil { return .official }
        return .web
    }

    // MARK: Relevance

    private static let stop: Set<String> = [
        "the", "a", "an", "is", "are", "was", "were", "what", "whats", "who", "when", "where", "why", "how", "do", "does",
        "did", "to", "of", "in", "on", "for", "and", "or", "it", "its", "my", "me", "i", "you", "best", "good", "can",
        "should", "with", "about", "tell", "as", "at", "by", "from", "this", "that", "there", "be", "any", "some", "get",
        "go", "up", "out", "today", "now", "latest", "new", "news", "december", "november", "2026",
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func stem(_ word: String) -> String {
        word.replacingOccurrences(of: #"(ies|es|s)$"#, with: "", options: .regularExpression)
    }

    /// The words that matter in a question, for checking a result is about the same thing.
    static func keyWords(_ text: String) -> [String] {
        Array(Set(words(text))).filter { $0.count > 2 && !stop.contains($0) }.map(stem)
    }

    /// Shares no word that matters with the question.
    static func offTopic(_ result: SearchResult, _ keys: [String]) -> Bool {
        guard !keys.isEmpty else { return false }
        let text = " " + words("\(result.title) \(result.snippet)").map(stem).joined(separator: " ")
        return !keys.contains { text.contains(" " + $0) }
    }

    // MARK: Ranking

    /// Puts results in the order the question trusts. For news-like questions the date leads within
    /// trusted sources; otherwise the kind of source leads. Off-topic results and forums go last
    /// (forums are dropped for facts when there's enough else to go on).
    static func ranked(_ results: [SearchResult], plan: SearchPlan, question: String) -> [SearchResult] {
        let keys = keyWords(question)
        var scored = results.enumerated().map { offset, result in
            let kind = kind(of: result.url)
            return (offset: offset, result: result, kind: kind,
                    rank: plan.trust.firstIndex(of: kind) ?? plan.trust.count,
                    date: WebSearch.parseDate(result.date), off: offTopic(result, keys))
        }
        if plan.forums == .never {
            let rest = scored.filter { $0.kind != .forum && !$0.off }
            if rest.count >= 3 { scored = scored.filter { $0.kind != .forum } }
        }
        return scored.sorted { a, b in
            if a.off != b.off { return !a.off }
            let aForum = a.kind == .forum && plan.forums != .mix
            let bForum = b.kind == .forum && plan.forums != .mix
            if aForum != bForum { return !aForum }
            if plan.byDate {
                let ga = a.rank <= 2 ? 0 : 1
                let gb = b.rank <= 2 ? 0 : 1
                if ga != gb { return ga < gb }
                if let da = a.date, let db = b.date, da != db { return da > db }
            }
            if a.rank != b.rank { return a.rank < b.rank }
            if let da = a.date, let db = b.date, da != db { return da > db }
            return a.offset < b.offset
        }
        .map(\.result)
    }

    /// The same story syndicated on several sites counts once.
    static func deduped(_ results: [SearchResult]) -> [SearchResult] {
        var seen = Set<String>()
        return results.filter { result in
            let key = String(result.title.lowercased()
                .replacingOccurrences(of: #"\s*[|\-–—:]\s*[^|\-–—:]{2,40}$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
                .prefix(70))
            guard key.count >= 12 else { return true }
            return seen.insert(key).inserted
        }
    }

    // MARK: Credit

    // parity:SOURCE_NAMES
    private static let names: [String: String] = [
        "espn.com": "ESPN", "latimes.com": "LA Times", "nytimes.com": "New York Times", "apnews.com": "AP",
        "reuters.com": "Reuters", "bbc.com": "BBC", "bbc.co.uk": "BBC", "npr.org": "NPR", "cnn.com": "CNN",
        "nbcnews.com": "NBC News", "cbsnews.com": "CBS News", "abcnews.go.com": "ABC News", "abcnews.com": "ABC News",
        "wikipedia.org": "Wikipedia", "deadline.com": "Deadline", "variety.com": "Variety", "ktla.com": "KTLA",
        "abc7.com": "ABC7", "nbclosangeles.com": "NBC LA", "laist.com": "LAist", "eater.com": "Eater",
        "theverge.com": "The Verge", "techcrunch.com": "TechCrunch", "washingtonpost.com": "Washington Post",
        "theguardian.com": "The Guardian", "bloomberg.com": "Bloomberg", "cnbc.com": "CNBC", "reddit.com": "Reddit",
        "youtube.com": "YouTube", "allrecipes.com": "Allrecipes", "foodnetwork.com": "Food Network",
        "rtings.com": "RTINGS", "consumerreports.org": "Consumer Reports", "nba.com": "NBA.com", "nfl.com": "NFL.com",
        "billboard.com": "Billboard", "rollingstone.com": "Rolling Stone", "pitchfork.com": "Pitchfork",
        "hollywoodreporter.com": "Hollywood Reporter", "tastingtable.com": "Tasting Table", "qz.com": "Quartz",
        "usda.gov": "USDA", "cdc.gov": "CDC", "nih.gov": "NIH", "noaa.gov": "NOAA", "weather.gov": "National Weather Service",
        "nasa.gov": "NASA", "census.gov": "Census Bureau", "fda.gov": "FDA", "irs.gov": "IRS", "nps.gov": "National Park Service",
        "ca.gov": "California state", "britannica.com": "Britannica", "mayoclinic.org": "Mayo Clinic", "who.int": "WHO",
        "clevelandclinic.org": "Cleveland Clinic", "nationalgeographic.com": "National Geographic", "quora.com": "Quora",
        "ucanr.edu": "UC Agriculture", "statista.com": "Statista", "seriouseats.com": "Serious Eats", "cnet.com": "CNET",
        "theinfatuation.com": "The Infatuation", "usatoday.com": "USA Today", "imdb.com": "IMDb", "x.com": "X",
    ]

    /// "LA Times", "USDA", "Someblog": a source in plain words.
    static func name(of url: String) -> String? {
        guard let raw = URL(string: url)?.host() else { return nil }
        let host = raw.lowercased().replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        if let known = names.keys.filter({ host == $0 || host.hasSuffix("." + $0) }).max(by: { $0.count < $1.count }) {
            return names[known]
        }
        let parts = host.split(separator: ".")
        let main = parts.count >= 2 ? String(parts[parts.count - 2]) : host
        if host.range(of: #"\.(gov|edu|mil)$"#, options: .regularExpression) != nil, main.count <= 5 { return main.uppercased() }
        return main.prefix(1).uppercased() + main.dropFirst()
    }

    private static func forumName(_ url: String) -> String {
        let name = name(of: url) ?? "forums"
        return name == "Reddit" || name == "Quora" ? "\(name) users" : "posts on \(name)"
    }

    /// "— per USDA": the most trusted source among the first five. Opinion answers that lean on
    /// forums say so ("per RTINGS and Reddit users"); a fact backed only by forums says
    /// "per Reddit users" so it reads as what people say, not as a fact.
    static func credit(_ results: [SearchResult], plan: SearchPlan) -> String {
        let top = Array(results.prefix(5))
        guard let best = top.min(by: { kind(of: $0.url) < kind(of: $1.url) }) else { return "" }
        if kind(of: best.url) == .forum { return "\n\n— per \(forumName(best.url))" }
        guard let name = name(of: best.url) else { return "" }
        if plan.forums == .mix, let forum = top.first(where: { kind(of: $0.url) == .forum }) {
            return "\n\n— per \(name) and \(forumName(forum.url))"
        }
        return "\n\n— per \(name)"
    }
}
