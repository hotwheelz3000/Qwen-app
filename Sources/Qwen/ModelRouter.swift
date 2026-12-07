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

    static func tier(for history: [ChatMessage], searched: Bool) -> ModelTier {
        if searched { return .smart }
        guard let last = history.last(where: { $0.role == .user })?.content.lowercased() else { return .smart }
        if last.count > 160 || history.count > 8 { return .smart }
        if smartPhrases.contains(where: { last.contains($0) }) { return .smart }
        return .fast
    }
}
