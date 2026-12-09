import Foundation

/// One message in a chat. `isError` marks a reply that failed (shown in red, never sent back to the model).
struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    var id = UUID()
    var role: Role
    /// The Detailed switch was on when this question was sent: answer in full, not briefly.
    var detailed: Bool?
    /// Research mode: several searches, whole articles, a long organized answer (Mac brain).
    var research: Bool?
    var content: String
    var isError = false
    /// Speed of a finished reply, shown under it.
    var stats: ReplyStats?
    /// Web results the reply was based on, listed under it.
    var sources: [SearchResult]?
    /// The search provider's own short answer, kept so a resumed reply can reuse it.
    var searchSummary: String?
    /// Why web search didn't run or failed, shown under the reply.
    var searchNote: String?
    /// The app was sent to the background and the reply was cut off; it resumes when the app is back.
    var interrupted: Bool?
    /// Worked out by the app's calculator, not the model.
    var calculated: Bool?
    /// Which model wrote it, e.g. "QWEN3 4B", shown in its readout.
    var model: String?
    /// 👎 was tapped on this reply.
    var flagged: Bool?
}

struct ReplyStats: Codable, Hashable, Sendable {
    var tokens: Int
    var tokensPerSecond: Double
    var seconds: Double

    var label: String {
        String(format: "%.1f t/s · %d tok · %.1f s", tokensPerSecond, tokens, seconds)
    }
}

/// A saved chat. Kept on the phone in Documents/conversations.json.
struct Conversation: Identifiable, Codable, Hashable, Sendable {
    static let untitled = "New Chat"

    var id = UUID()
    var title = Conversation.untitled
    var messages: [ChatMessage] = []
    var updatedAt = Date()
}
