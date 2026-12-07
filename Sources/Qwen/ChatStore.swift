import Foundation
import Observation

/// All chats, the reply being streamed, and the server status.
@MainActor
@Observable
final class ChatStore {
    var conversations: [Conversation] = []
    var streamingID: UUID?
    /// The chat on screen. nil shows the greeting; the chat is made on the first send.
    var currentID: UUID?
    var status: ServerStatus = .unknown
    /// The control helper's view of the server; nil when the helper can't be reached.
    var control: ControlState?
    /// A Start / Stop / Restart is in progress.
    var controlBusy = false
    var controlError: String?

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

    func delete(_ id: UUID) {
        if streamingID == id { stop() }
        if currentID == id { currentID = nil }
        conversations.removeAll { $0.id == id }
        save()
    }

    func refreshStatus() async {
        async let server = LlamaClient.status()
        async let helper = LlamaClient.controlState()
        let (serverStatus, helperState) = await (server, helper)
        control = helperState
        if let helperState, serverStatus == .offline {
            status = helperState.running ? .starting : .stopped
        } else {
            status = serverStatus
        }
    }

    /// Start / stop / restart the server through the helper, then wait until it answers (or is gone).
    func controlServer(_ action: ControlAction) async {
        guard !controlBusy else { return }
        controlBusy = true
        controlError = nil
        defer { controlBusy = false }
        do {
            try await LlamaClient.control(action)
            if action != .stop { status = .starting }
            for _ in 0..<45 {
                await refreshStatus()
                if action == .stop ? status != .online : status == .online { break }
                try? await Task.sleep(for: .seconds(2))
            }
        } catch {
            controlError = "Couldn't reach the helper on your Mac. \(error.localizedDescription)"
            await refreshStatus()
        }
    }

    /// Sends in the current chat, starting a new one if none is open.
    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, streamingID == nil else { return }

        let id: UUID
        if let current = currentID, index(of: current) != nil {
            id = current
        } else {
            let conversation = Conversation()
            conversations.append(conversation)
            id = conversation.id
            currentID = id
        }
        guard let index = index(of: id) else { return }

        conversations[index].messages.append(ChatMessage(role: .user, content: trimmed))
        if conversations[index].title == Conversation.untitled {
            conversations[index].title = String(trimmed.prefix(40))
        }
        startReply(at: index)
    }

    /// Drops the last reply and asks again.
    func retry(in id: UUID) {
        guard streamingID == nil, let index = index(of: id) else { return }
        while conversations[index].messages.last?.role == .assistant {
            conversations[index].messages.removeLast()
        }
        guard conversations[index].messages.last?.role == .user else { return }
        startReply(at: index)
    }

    private func startReply(at index: Int) {
        let id = conversations[index].id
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
        conversations = saved.filter { !$0.messages.isEmpty }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
