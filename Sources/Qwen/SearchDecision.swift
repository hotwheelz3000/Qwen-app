import Foundation

/// Decides on its own whether a message needs a web search: keywords first, then a quick yes/no from the model.
enum SearchDecision {
    /// Single words that point at something current.
    private static let freshWords: Set<String> = [
        "latest", "today", "tonight", "yesterday", "tomorrow", "news", "current", "currently", "recent",
        "recently", "now", "score", "scores", "standings", "price", "prices", "stock", "weather", "forecast",
        "election", "schedule", "released", "release", "trending", "won", "wins", "winner",
        "2024", "2025", "2026", "2027", "upcoming", "live", "rumor", "rumors", "playoffs", "finals",
    ]

    private static let freshPhrases = [
        "who won", "who is the", "who's the", "right now", "this week", "this month", "this year",
        "last night", "last week", "how much is", "how much does", "what happened", "is it true",
        "when does", "when is", "box office", "new album", "new song",
    ]

    /// Asks that rarely need the web.
    /// Only pure writing and wording jobs; everything else that's unclear goes to the model check.
    private static let offlineStarts = [
        "write", "rewrite", "summarize", "translate", "fix", "help me write", "poem", "story",
        "draft", "brainstorm", "calculate", "proofread", "reword",
    ]

    /// Words that mean "right now": these searches use the news feed.
    private static let breakingWords: Set<String> = [
        "today", "tonight", "yesterday", "now", "live", "breaking", "latest", "score", "scores", "this week",
        // Things that happen to people, places and companies: news, so search the news first.
        "closing", "closed", "closes", "shut", "shutting", "shuts", "bankrupt", "bankruptcy", "died", "dies", "dead", "death", "fired", "arrested", "charged", "sued", "lawsuit", "announced", "announces", "cancelled", "canceled", "recall", "recalled", "traded", "signed", "signs", "injured", "injury", "resigned", "resigns", "happened", "happening", "news", "update", "reopening", "divorce", "outage", "strike", "layoffs", "protest", "verdict", "acquired", "merger", "banned",
    ]

    /// Asks about something happening now (scores, today's news), not just something recent.
    static func isBreaking(_ text: String) -> Bool {
        let lower = text.lowercased()
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return !words.isDisjoint(with: breakingWords) || lower.contains("this week") || lower.contains("right now")
    }

    /// Asks whose answer is a whole page (a recipe, steps), not a fact: those searches fetch page text.
    private static let pageWords = [
        "recipe", "ingredients", "instructions", "step by step", "steps to", "how to make", "how do i make",
        "how to cook", "how to bake", "guide", "tutorial", "directions",
        // A round-up of many games is one scoreboard page, not one game's recap.
        "scores", "results", "standings", "schedule", "scoreboard",
    ]

    static func wantsPage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return (pageWords + RemoteConfig.lowercased(RemoteConfig.current.pageWords)).contains { lower.contains($0) }
    }

    /// "Why / how / what happened" questions are answered from whole articles, not previews.
    /// (Events, not how-tos: "how do I make…" is a recipe, "how does X work" is timeless.)
    static func wantsArticles(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !wantsPage(trimmed) else { return false }
        return trimmed.range(of: #"(?i)^(why|how (did|come)|what happened|what's going on)\b"#,
                             options: .regularExpression) != nil
            || trimmed.range(of: #"(?i)\bwhy (is|are|did|was|were|does)\b"#, options: .regularExpression) != nil
    }

    /// Recipes, how-tos and other timeless asks: no "as of <month>" in the query, no news re-search.
    static func isTimeless(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return (wantsPage(trimmed) && !isBreaking(trimmed))
            || trimmed.range(of: #"(?i)^(how (do|does|to|can|should)|what is (a|an)|define|explain)\b"#,
                             options: .regularExpression) != nil
    }

    private static let localWords = [
        "near me", "nearby", "around me", "open now", "open today", "closest", "in town", "delivery", "hours",
        "is it open", "still open", "local",
    ]

    /// Asks about something nearby: the search adds the city from Memory.
    static func wantsLocal(_ text: String) -> Bool {
        let lower = text.lowercased()
        return localWords.contains { lower.contains($0) }
    }

    /// Phrases that ask for a search outright.
    private static let searchPhrases = [
        "search", "look up", "lookup", "google", "online", "on the web", "from the web", "the internet",
        "website", "web site", "find me", "link to",
    ]

    /// Words that start a follow-up which only makes sense with the message before it.
    private static let followUpStarts = [
        "what about", "how about", "and ", "also", "more", "from the", "from ", "on the web", "search",
        "look it up", "same", "that", "this", "it ", "them", "those", "why", "really", "source", "where",
    ]

    private static let acknowledgements: Set<String> = [
        "thanks", "thank you", "thx", "ty", "ok", "okay", "k", "cool", "nice", "great", "lol", "lmao", "yes",
        "no", "yep", "nope", "got it", "perfect", "awesome", "bet", "word", "good", "wow", "hi", "hello", "hey",
    ]

    /// What to search for: the latest message, joined with the one before it when the latest is a short
    /// follow-up ("from the web", "what about tomorrow") that can't stand on its own.
    static func searchQuestion(from history: [ChatMessage], kind: Turns.Kind? = nil) -> String? {
        let asks = history.filter { $0.role == .user }.map(\.content)
        guard let last = asks.last else { return nil }
        if asks.count >= 2, kind == .followUp { return "\(asks[asks.count - 2])\nFollow-up: \(last)" }
        if kind == .new { return last }
        let lower = last.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // "thanks", "ok", "lol": a reply, not a question, so never a search.
        let bare = lower.trimmingCharacters(in: .punctuationCharacters.union(.symbols).union(.whitespaces))
        if acknowledgements.contains(bare) { return nil }
        guard asks.count >= 2 else { return last }
        let words = lower.split(whereSeparator: \.isWhitespace).count
        // A message that names its own subject (a name, a site) stands alone, however short:
        // "Why is Roscoe's closing" is a new question, not a follow-up to the last one.
        let namesSubject = site(in: last) != nil || last.split(whereSeparator: \.isWhitespace).dropFirst().contains { word in
            guard let first = word.first, first.isUppercase, word.count > 1 else { return false }
            return word != "I" && !word.hasPrefix("I'")
        }
        let isFollowUp = !namesSubject
            && (words <= 4 || (words <= 10 && followUpStarts.contains { lower.hasPrefix($0) }))
        guard isFollowUp else { return last }
        return "\(asks[asks.count - 2])\nFollow-up: \(last)"
    }

    /// The website named in a message ("recipe.com", "from recipe .com", "on espn.com"), if any.
    /// Sites people name without ".com". Reddit counts whenever it's mentioned; the others only
    /// after "on", "from", "in" or "according to" ("reviews on yelp"), so "amazon rainforest" stays general.
    private static let namedSites: [(String, String)] = [
        ("youtube", "youtube.com"), ("wikipedia", "wikipedia.org"), ("imdb", "imdb.com"),
        ("rotten tomatoes", "rottentomatoes.com"), ("yelp", "yelp.com"), ("amazon", "amazon.com"),
        ("allrecipes", "allrecipes.com"), ("genius", "genius.com"), ("espn", "espn.com"),
        ("tiktok", "tiktok.com"), ("twitter", "x.com"), ("letterboxd", "letterboxd.com"),
        ("goodreads", "goodreads.com"), ("github", "github.com"), ("stack overflow", "stackoverflow.com"),
        ("tripadvisor", "tripadvisor.com"), ("pitchfork", "pitchfork.com"), ("metacritic", "metacritic.com"),
    ]

    /// Asks for what people think (reviews, recommendations, "worth it"): Claude would read forums
    /// like Reddit for these, so they get a Reddit search alongside the normal one.
    private static let opinionWords = [
        "review", "reviews", "worth it", "recommend", "recommendation", "best ", "opinion", "opinions",
        "thoughts on", "people say", "people think", "is it good", "any good", "which is better", " vs ",
        "versus", "should i buy", "should i get", "experience with", "overrated", "underrated", "tips for",
    ]

    /// "Best" about a measurable thing (a state, a season, who makes the most…) is a fact, not an
    /// opinion: "best state to grow strawberries" has an answer in USDA numbers, not Reddit threads.
    /// (Same patterns as FACT_BEST / FACT_WORDS in mac/brain.js.)
    private static let factBest = #"(?i)\bbest (state|states|country|countries|region|regions|city for|cities for|time|times|month|months|season|seasons|day|days|year|age|soil|climate|temperature|temp|conditions|zone|altitude|latitude|way to (store|keep|grow|plant|preserve|freeze|thaw|reheat|clean|remove)|place to (grow|plant|see|watch|view))\b"#
    private static let factWords = #"(?i)\b(which (state|country|city)|most (produced|grown|populous)|largest producer|top producer|produces the most|grows the most|leading producer|ranked|ranking|statistics|stats on|how many|how much|percent|percentage|record|highest|lowest|tallest|biggest|smallest)\b"#

    static func wantsOpinions(_ text: String) -> Bool {
        let lower = " \(text.lowercased()) "
        let hits = opinionWords.filter { lower.contains($0) }
        guard !hits.isEmpty else { return false }
        // Only "best" matched and it's about a measurable thing: a fact question.
        if hits.allSatisfy({ $0 == "best " }),
           text.range(of: factBest, options: .regularExpression) != nil
            || text.range(of: factWords, options: .regularExpression) != nil {
            return false
        }
        return true
    }

    static func site(in text: String) -> String? {
        if let domain = domain(in: text) { return domain }
        let lower = text.lowercased()
        if lower.range(of: #"\b(reddit|subreddit|r/[a-z0-9_]+)\b"#, options: .regularExpression) != nil { return "reddit.com" }
        for (name, domain) in namedSites
        where lower.range(of: #"\b(on|from|in|at|according to|via)\s+\#(name)\b"#, options: .regularExpression) != nil {
            return domain
        }
        return nil
    }

    private static func domain(in text: String) -> String? {
        let lower = text.lowercased().replacingOccurrences(of: #"\s+\.\s*"#, with: ".", options: .regularExpression)
        let pattern = #"\b((?:[a-z0-9-]+\.)+(?:com|org|net|io|co|gov|edu|tv|dev|app|me|us|uk|ca|news|info|ai|fm))\b"#
        // The last site named wins, so "what about allrecipes.com" after a recipe.com question moves on.
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.matches(in: lower, range: NSRange(lower.startIndex..., in: lower)).last,
              let range = Range(match.range(at: 1), in: lower)
        else { return nil }
        var host = String(lower[range])
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// true / false when the words settle it; nil when it's unclear.
    static func fromKeywords(_ text: String) -> Bool? {
        let lower = text.lowercased()
        let config = RemoteConfig.current
        if RemoteConfig.lowercased(config.noSearchWords).contains(where: { lower.contains($0) }) { return false }
        if site(in: text) != nil || (searchPhrases + RemoteConfig.lowercased(config.searchWords)).contains(where: { lower.contains($0) }) {
            return true
        }
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !words.isDisjoint(with: freshWords) { return true }
        if freshPhrases.contains(where: { lower.contains($0) }) { return true }
        if offlineStarts.contains(where: { lower.hasPrefix($0) }) { return false }
        return nil
    }

    /// Always search, so answers never come from the model's out-of-date memory, except for
    /// writing jobs and small talk, where the web adds nothing.
    static func needsSearch(_ text: String, away: Bool) async -> Bool {
        guard WebSearch.alwaysEnabled else { return await needsSearchSelective(text, away: away) }
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        let chat = ["write", "rewrite", "translate", "proofread", "reword", "summarize", "poem", "story",
                    "tell me a joke", "joke", "brainstorm", "draft", "hi", "hey", "hello", "good morning",
                    "good night", "how are you", "thank"]
        let writing = chat.contains { lower == $0 || lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ",") }
        return !writing
    }

    /// "Always search" off: search only when the question looks like it needs current info.
    static func needsSearchSelective(_ text: String, away: Bool) async -> Bool {
        if let decided = fromKeywords(text) { return decided }
        // Something happened (closing, died, traded…): always look up the latest.
        if isBreaking(text) { return true }
        // No model check (it cost 2-5 s): a quick guess with Claude's rule instead. Something specific
        // (a name, a number, a product, a place) may have changed, so search; timeless questions,
        // writing and chat don't.
        return quickGuess(text)
    }

    private static let timelessStarts = [
        "explain", "how does", "how do", "how can", "why ", "what is a ", "what is an ", "what's a ", "define",
        "tell me a", "joke", "hi", "hey", "hello", "help me", "can you", "could you", "give me", "make ",
        "write", "list ", "ideas", "thank",
    ]
    private static let specificWords = [
        "price", "cost", "open", "near", "review", "recipe", "buy", "best", "cheapest", "hours", "address",
        "phone number", "release", "tickets", "where to", "where can",
    ]

    static func quickGuess(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        if specificWords.contains(where: { lower.contains($0) }) { return true }
        // A capitalized word after the first one is usually a name: a person, place, team or product,
        // and names change ("Why is Roscoe's closing"), even in a "why" question.
        let words = text.split(whereSeparator: { $0.isWhitespace || $0 == "\n" }).dropFirst()
        let namesSomething = words.contains { word in
            guard let first = word.first, first.isUppercase, word != "I", !word.hasPrefix("I'") else { return false }
            return word.count > 1
        }
        if namesSomething { return true }
        if timelessStarts.contains(where: { lower.hasPrefix($0) }) { return false }
        return text.rangeOfCharacter(from: .decimalDigits) != nil
    }
}
