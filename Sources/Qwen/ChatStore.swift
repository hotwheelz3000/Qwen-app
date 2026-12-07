import Foundation
import Observation

/// All chats, the reply being streamed, and the server status.
@MainActor
@Observable
final class ChatStore {
    var conversations: [Conversation] = []
    var streamingID: UUID?
    var status: ServerStatus = .unknown

    private var streamTask: Task<Void, Never>?
    private let fileURL = URL.documentsDirectory.appending(path: "conversations.json")

    init() {
        load()
    }

    var sorted: [Conversation] {
        conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    func conversation(_ id: UUID) -> Conversation? {
        conversations.first { $0.id == id }
    }

    func newConversation() -> UUID {
        let conversation = Conversation()
        conversations.append(conversation)
        save()
        return conversation.id
    }

    func delete(_ id: UUID) {
        if streamingID == id { stop() }
        conversations.removeAll { $0.id == id }
        save()
    }

    func refreshStatus() async {
        status = await LlamaClient.status()
    }

    func send(_ text: String, in id: UUID) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, streamingID == nil, let index = index(of: id) else { return }

        conversations[index].messages.append(ChatMessage(role: .user, content: trimmed))
        if conversations[index].title == Conversation.untitled {
            conversations[index].title = String(trimmed.prefix(40))
        }
        let history = conversations[index].messages.filter { !$0.isError && !$0.content.isEmpty }
        let reply = ChatMessage(role: .assistant, content: "")
        conversations[index].messages.append(reply)
        conversations[index].updatedAt = Date()
        streamingID = id
        save()

        streamTask = Task { await self.stream(history: history, conversationID: id, replyID: reply.id) }
    }

    func stop() {
        streamTask?.cancel()
    }

    private func stream(history: [ChatMessage], conversationID: UUID, replyID: UUID) async {
        do {
            let request = try LlamaClient.chatRequest(history: history)
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                var body = ""
                for try await line in bytes.lines {
                    body += line
                    if body.count > 300 { break }
                }
                throw LlamaError.http(http.statusCode, body)
            }
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if let piece = LlamaClient.piece(fromLine: line), !piece.isEmpty {
                    append(piece, to: replyID, in: conversationID)
                }
            }
            status = .online
        } catch is CancellationError {
            // Stopped by the user; keep what arrived.
        } catch let error as URLError where error.code == .cancelled {
            // Same: the stop button cancels the request.
        } catch let error as URLError {
            markError(
                "Can't reach your Mac (\(error.localizedDescription)). Is the server running, and are you on home Wi-Fi?",
                replyID: replyID, in: conversationID
            )
            status = .offline
        } catch {
            markError(error.localizedDescription, replyID: replyID, in: conversationID)
        }
        finish(replyID: replyID, in: conversationID)
    }

    private func append(_ piece: String, to replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].content += piece
    }

    private func markError(_ text: String, replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].content = text
        conversations[index].messages[messageIndex].isError = true
    }

    private func finish(replyID: UUID, in conversationID: UUID) {
        if let index = index(of: conversationID),
           let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID }),
           conversations[index].messages[messageIndex].content.isEmpty {
            conversations[index].messages[messageIndex].content = "(stopped)"
            conversations[index].messages[messageIndex].isError = true
        }
        if let index = index(of: conversationID) {
            conversations[index].updatedAt = Date()
        }
        streamingID = nil
        streamTask = nil
        save()
    }

    private func index(of id: UUID) -> Int? {
        conversations.firstIndex { $0.id == id }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode([Conversation].self, from: data)
        else { return }
        conversations = saved
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
