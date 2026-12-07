import Foundation

/// Decides on its own whether a message needs a web search: keywords first, then a quick yes/no from the model.
enum SearchDecision {
    /// Single words that point at something current.
    private static let freshWords: Set<String> = [
        "latest", "today", "tonight", "yesterday", "tomorrow", "news", "current", "currently", "recent",
        "recently", "now", "score", "scores", "standings", "price", "prices", "stock", "weather", "forecast",
        "election", "schedule", "released", "release", "update", "trending", "won", "wins", "winner",
        "2024", "2025", "2026", "2027", "upcoming", "live", "rumor", "rumors", "playoffs", "finals",
    ]

    private static let freshPhrases = [
        "who won", "who is the", "who's the", "right now", "this week", "this month", "this year",
        "last night", "last week", "how much is", "how much does", "what happened", "is it true",
        "when does", "when is", "box office", "new album", "new song",
    ]

    /// Asks that rarely need the web.
    private static let offlineStarts = [
        "write", "rewrite", "explain", "summarize", "translate", "fix", "help me write", "make a",
        "give me a recipe", "recipe", "poem", "story", "code", "draft", "brainstorm", "what is a",
        "what does", "how do i", "how to", "define", "calculate",
    ]

    /// Words that mean "right now": these searches use the news feed.
    private static let breakingWords: Set<String> = [
        "today", "tonight", "yesterday", "now", "live", "breaking", "latest", "score", "scores", "this week",
    ]

    /// Asks about something happening now (scores, today's news), not just something recent.
    static func isBreaking(_ text: String) -> Bool {
        let lower = text.lowercased()
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return !words.isDisjoint(with: breakingWords) || lower.contains("this week") || lower.contains("right now")
    }

    /// true / false when the words settle it; nil when it's unclear.
    static func fromKeywords(_ text: String) -> Bool? {
        let lower = text.lowercased()
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !words.isDisjoint(with: freshWords) { return true }
        if freshPhrases.contains(where: { lower.contains($0) }) { return true }
        if offlineStarts.contains(where: { lower.hasPrefix($0) }) { return false }
        return nil
    }

    static func needsSearch(_ text: String, away: Bool) async -> Bool {
        if let decided = fromKeywords(text) { return decided }
        let system = """
        You decide whether answering a message needs a web search for up-to-date facts: news, sports, \
        prices, recent events, who currently holds a role, new releases, or anything that may have changed \
        since 2024. Reply with only yes or no.
        """
        return await LlamaClient.yesNo(system: system, user: String(text.prefix(600)), away: away) ?? false
    }
}
