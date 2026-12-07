import Foundation

/// One message in a chat. `isError` marks a reply that failed (shown in red, never sent back to the model).
struct ChatMessage: Identifiable, Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    var id = UUID()
    var role: Role
    var content: String
    var isError = false
}

/// A saved chat. Kept on the phone in Documents/conversations.json.
struct Conversation: Identifiable, Codable, Hashable, Sendable {
    static let untitled = "New Chat"

    var id = UUID()
    var title = Conversation.untitled
    var messages: [ChatMessage] = []
    var updatedAt = Date()
}
