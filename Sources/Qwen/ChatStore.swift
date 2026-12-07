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
    /// True when the home address didn't answer and the Tailscale (away) address did.
    var usingAway = false
    /// Text handed in by a qwen:// link, for the composer to pick up.
    var pendingDraft: String?
    /// What the reply being made is doing ("Searching the web…"), shown with the thinking dots.
    var activity: String?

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

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = index(of: id) else { return }
        conversations[index].title = trimmed
        save()
    }

    /// qwen://new?text=... opens a new chat with the text in the message box.
    func handle(_ url: URL) {
        guard url.scheme == "qwen" else { return }
        let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "text" }?.value ?? ""
        currentID = nil
        pendingDraft = text
    }

    func delete(_ id: UUID) {
        if streamingID == id { stop() }
        if currentID == id { currentID = nil }
        conversations.removeAll { $0.id == id }
        save()
    }

    /// Home address first; if it doesn't answer and an away address is set, Tailscale.
    func refreshStatus() async {
        var away = false
        var serverStatus = await LlamaClient.status(away: false)
        var helperState = await LlamaClient.controlState(away: false)
        if serverStatus == .offline, helperState == nil, ServerSettings.hasAwayURL {
            serverStatus = await LlamaClient.status(away: true)
            helperState = await LlamaClient.controlState(away: true)
            away = serverStatus != .offline || helperState != nil
        }
        usingAway = away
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
            try await LlamaClient.control(action, away: usingAway)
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
        let started = Date()
        var firstToken: Date?
        var pieces = 0
        var timings: LlamaClient.StreamChunk.Timings?
        do {
            // The phone may have left (or joined) home Wi-Fi since the last check: confirm the route
            // first, so the request doesn't hang on an address that can't answer.
            await ensureRoute()
            switch status {
            case .offline, .unknown:
                throw URLError(.cannotConnectToHost)
            case .stopped:
                throw RouteError.stopped
            default:
                break
            }
            var searchContext: String?
            if WebSearch.isEnabled, let query = history.last(where: { $0.role == .user })?.content {
                activity = "Searching the web…"
                do {
                    let results = try await WebSearch.search(query)
                    try Task.checkCancellation()
                    if results.isEmpty {
                        setSearch(note: "No web results found.", sources: nil, replyID: replyID, in: conversationID)
                    } else {
                        searchContext = WebSearch.context(for: results)
                        setSearch(note: nil, sources: results, replyID: replyID, in: conversationID)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    setSearch(note: error.localizedDescription, sources: nil, replyID: replyID, in: conversationID)
                }
                activity = "Reading results…"
            }
            let request = try LlamaClient.chatRequest(history: history, away: usingAway, searchContext: searchContext)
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
                guard let chunk = LlamaClient.parse(line: line) else { continue }
                if let piece = chunk.text, !piece.isEmpty {
                    if firstToken == nil { firstToken = Date() }
                    pieces += 1
                    append(piece, to: replyID, in: conversationID)
                }
                if let chunkTimings = chunk.timings { timings = chunkTimings }
            }
            status = .online
            setStats(
                Self.stats(timings: timings, started: started, firstToken: firstToken, pieces: pieces),
                replyID: replyID, in: conversationID
            )
        } catch is CancellationError {
            // Stopped by the user; keep what arrived.
        } catch let error as URLError where error.code == .cancelled {
            // Same: the stop button cancels the request.
        } catch let error as URLError {
            let hint = ServerSettings.hasAwayURL
                ? "Is the server running, and is Tailscale on?"
                : "Is the server running, and are you on home Wi-Fi?"
            markError("Can't reach your Mac (\(error.localizedDescription)). \(hint)", replyID: replyID, in: conversationID)
            status = .offline
        } catch {
            markError(error.localizedDescription, replyID: replyID, in: conversationID)
        }
        finish(replyID: replyID, in: conversationID)
    }

    /// Quick check of the address in use; if it doesn't answer, try home and Tailscale again.
    private func ensureRoute() async {
        if await LlamaClient.status(away: usingAway) == .online {
            status = .online
            return
        }
        await refreshStatus()
    }

    enum RouteError: LocalizedError {
        case stopped

        var errorDescription: String? {
            "The server on your Mac is stopped. Tap Start server, or Start in Settings."
        }
    }

    /// The server's own numbers when it sends them; otherwise measured here (one piece ≈ one token).
    private static func stats(
        timings: LlamaClient.StreamChunk.Timings?, started: Date, firstToken: Date?, pieces: Int
    ) -> ReplyStats? {
        let total = Date().timeIntervalSince(started)
        if let timings, let speed = timings.predictedPerSecond, let tokens = timings.predictedN {
            return ReplyStats(tokens: tokens, tokensPerSecond: speed, seconds: total)
        }
        guard pieces > 0, let firstToken else { return nil }
        let writing = max(Date().timeIntervalSince(firstToken), 0.001)
        return ReplyStats(tokens: pieces, tokensPerSecond: Double(pieces) / writing, seconds: total)
    }

    private func setSearch(note: String?, sources: [SearchResult]?, replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].sources = sources
        conversations[index].messages[messageIndex].searchNote = note
    }

    private func setStats(_ stats: ReplyStats?, replyID: UUID, in conversationID: UUID) {
        guard let stats, let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].stats = stats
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
        activity = nil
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
