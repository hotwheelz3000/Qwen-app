import Foundation

/// Picks the model for each reply: the fast 4B for short, simple messages; the smart 9B for
/// anything built from web results, longer asks, explanations, writing, code and long chats.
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
        if pageText { return .smart }
        if history.last(where: { $0.role == .user })?.imageData != nil { return .smart }
        guard let last = history.last(where: { $0.role == .user })?.content.lowercased() else { return .smart }
        if smartPhrases.contains(where: { last.contains($0) }) { return .smart }
        if searched {
            let words = last.split(whereSeparator: \.isWhitespace).count
            return words <= 14 ? .fast : .smart
        }
        if last.count > 160 || history.count > 8 { return .smart }
        return .fast
    }
}
