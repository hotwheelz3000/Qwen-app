import Foundation

/// Picks the model for each reply: the fast 4B for short, simple messages; the smart 9B for
/// longer asks, explanations, writing, code and long chats. Answers read off the web (lookups,
/// recipes, steps) go to the 4B: it only has to restate what the results say.
enum ModelRouter {
    private static let smartPhrases = [
        "explain", "why ", "how does", "how do", "how can", "how to", "compare", "difference", "versus", " vs",
        "write", "rewrite", "essay", "story", "poem", "lyrics", "code", "script", "function", "debug", "plan",
        "analy", "summar", "steps", "recipe", "pros and cons", "should i", "help me", "list", "ideas",
        "brainstorm", "review", "translate", "outline",
    ]

    /// `searched`: web results were added. `pageText`: whole pages were added (a recipe, steps,
    /// a named website), which is long reading and goes to the 9B. Simple lookups (scores, dates,
    /// who won) go to the 4B even with search results, so they come back in seconds.
    static func tier(for history: [ChatMessage], searched: Bool, pageText: Bool = false) -> ModelTier {
        // Copying a recipe or steps out of a page is easy work, and the 4B writes ~2.5x faster.
        // Detailed answers are long writing: the 9B.
        if history.last(where: { $0.role == .user })?.detailed == true { return .smart }
        if pageText { return .fast }
        guard let last = history.last(where: { $0.role == .user })?.content.lowercased() else { return .smart }
        if searched {
            // Something that happened ("why is…", "what happened"): read with the 9B, like the brain.
            if SearchDecision.wantsArticles(last) || SearchDecision.isBreaking(last) && !SearchDecision.wantsPage(last) {
                return .smart
            }
            let reading = ["recipe", "steps", "list", "how to"]
            let phrases = smartPhrases.filter { !reading.contains($0) }
            if phrases.contains(where: { last.contains($0) }) { return .smart }
            let words = last.split(whereSeparator: \.isWhitespace).count
            return words <= 14 ? .fast : .smart
        }
        if smartPhrases.contains(where: { last.contains($0) }) { return .smart }
        if last.count > 160 || history.count > 8 { return .smart }
        return .fast
    }
}
