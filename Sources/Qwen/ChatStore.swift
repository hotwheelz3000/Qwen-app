import Foundation
import Observation
import UserNotifications

#if canImport(UIKit)
import UIKit
#endif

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
    /// "Update Mac now": running, and what it said.
    var updating = false
    /// A short note shown at the bottom of the chat for a few seconds (after 👎).
    var toast: String?
    var updateMessage: String?
    /// True when the home address didn't answer and the Tailscale (away) address did.
    var usingAway = false
    /// Text handed in by a qwen:// link, for the composer to pick up.
    var pendingDraft: String?
    /// The loaded model's file name on the Mac, e.g. "Qwen3-4B-Instruct-2507-Q4_K_M.gguf".
    var modelID: String?
    /// The fast model's file name (port 8082); nil when it isn't running.
    var fastModelID: String?
    var fastOnline = false
    /// The brain (mac/brain.js, port 8083) answers: it does search and model choice on the Mac.
    var brainOnline = false
    /// What the reply being made is doing ("Searching the web…"), shown with the thinking dots.
    var activity: String?

    private var streamTask: Task<Void, Never>?
    /// Foreground state, from the scene phase.
    private var isActive = true
    /// The app went to the background while a reply was coming in.
    private var backgroundedDuringStream = false
    /// The Stop button was tapped (so a cancelled request is not an interruption).
    private var userStopped = false
    /// A chat whose reply was cut off in the background, resumed when the app is active again.
    private var resumeID: UUID?
    #if canImport(UIKit)
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    #endif
    private let fileURL = URL.documentsDirectory.appending(path: "conversations.json")

    init() {
        load()
        Task { await RemoteConfig.refresh() }
    }

    var sorted: [Conversation] {
        conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// "QWEN3 4B" from the model's file name, for the readouts.
    var modelLabel: String {
        Self.label(for: modelID)
    }

    /// "QWEN3 4B" from a model file name or path.
    static func label(for modelID: String?) -> String {
        guard let id = modelID else { return "QWEN" }
        // The id can be a full path on the Mac; keep only the file name.
        let file = id.split(separator: "/").last.map(String.init) ?? id
        let name = file.replacingOccurrences(of: ".gguf", with: "")
        let parts = name.split(separator: "-").prefix(2)
        return parts.joined(separator: " ").uppercased()
    }

    /// Which way the app reaches the Mac, or why it can't.
    var routeLabel: String {
        switch status {
        case .online: (usingAway ? "TAILSCALE" : "HOME WI-FI") + (brainOnline ? " · BRAIN" : "")
        default: status.label.uppercased()
        }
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
        if serverStatus == .online, modelID == nil {
            modelID = await LlamaClient.modelID(away: away)
        }
        fastOnline = await LlamaClient.status(away: away, tier: .fast) == .online
        if RemoteConfig.current.brain != false {
            brainOnline = await LlamaClient.brainOnline(away: away)
        } else {
            brainOnline = false
        }
        if fastOnline, fastModelID == nil {
            fastModelID = await LlamaClient.modelID(away: away, tier: .fast)
        }
        if let helperState, serverStatus == .offline {
            status = helperState.running ? .starting : .stopped
        } else {
            status = serverStatus
        }
    }

    /// 👎 on a reply: saved on the Mac with what the brain did, and a report is copied to paste to Claude.
    func flag(_ messageID: UUID, in conversationID: UUID) async {
        guard let index = index(of: conversationID),
              let row = conversations[index].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        let reply = conversations[index].messages[row]
        let question = conversations[index].messages[..<row].last(where: { $0.role == .user })?.content ?? ""
        conversations[index].messages[row].flagged = true
        save()
        var trace: [String] = []
        var saved = false
        if brainOnline {
            if let lines = try? await LlamaClient.sendFeedback(
                question: question, answer: reply.content, model: reply.model, away: usingAway
            ) {
                trace = lines
                saved = true
            }
        }
        var report = ["Qwen 👎", "Q: \(question)", "A: \(reply.content)", "Answered by: \(reply.model ?? modelLabel)"]
        if let sources = reply.sources, !sources.isEmpty {
            report.append("Sources: " + sources.prefix(6).map(\.url).joined(separator: ", "))
        }
        if !trace.isEmpty { report.append("Brain did:\n" + trace.joined(separator: "\n")) }
        #if canImport(UIKit)
        UIPasteboard.general.string = report.joined(separator: "\n")
        #endif
        toast = saved ? "Saved on your Mac. Report copied: paste it to Claude." : "Report copied: paste it to Claude."
        Task {
            try? await Task.sleep(for: .seconds(4))
            toast = nil
        }
    }

    func updateMac() async {
        guard !updating else { return }
        updating = true
        updateMessage = nil
        defer { updating = false }
        do {
            let result = try await LlamaClient.updateMac(away: usingAway)
            let names: [String: String] = [
                "brain.js": "Brain", "control.js": "Helper", "start-fast.sh": "Fast model",
                "start-server.sh": "Smart model", "update.sh": "Updater",
            ]
            let changed = (result.updated ?? []).map { names[$0] ?? $0 }
            var message = changed.isEmpty ? "Already up to date." : "Updated: " + changed.joined(separator: ", ") + "."
            if let version = result.brainVersion { message += " Brain version \(version)." }
            if let skipped = result.skipped, !skipped.isEmpty { message += " Skipped: " + skipped.joined(separator: "; ") }
            updateMessage = message
            await refreshStatus()
        } catch LlamaError.http(409, _) {
            updateMessage = "An update is already running on your Mac. Try again in a minute."
        } catch LlamaError.http(404, _) {
            updateMessage = "Your Mac's helper doesn't have this button yet. It updates itself within 6 hours (or run sh ~/.qwen-app/update.sh once on the Mac)."
        } catch {
            updateMessage = "Couldn't reach the helper on your Mac. \(error.localizedDescription)"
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
    func send(_ text: String, detailed: Bool = false, research: Bool = false) {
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
        // Plain math is answered exactly here, whatever the chat was about.
        if detailed || research, let last = conversations[index].messages.indices.last {
            conversations[index].messages[last].detailed = true
            if research { conversations[index].messages[last].research = true }
        }
        // "remember …" / "forget …" / "what do you remember?" are handled on the phone.
        if let result = Memory.command(trimmed) {
            var reply = ChatMessage(role: .assistant, content: result)
            reply.model = "MEMORY"
            conversations[index].messages.append(reply)
            conversations[index].updatedAt = Date()
            save()
            return
        }
        if !detailed, !research, let result = Converter.answer(trimmed) {
            var reply = ChatMessage(role: .assistant, content: result)
            reply.model = "CONVERT"
            conversations[index].messages.append(reply)
            conversations[index].updatedAt = Date()
            save()
            return
        }
        if let result = Calculator.answer(trimmed) {
            var reply = ChatMessage(role: .assistant, content: result)
            reply.calculated = true
            conversations[index].messages.append(reply)
            conversations[index].updatedAt = Date()
            save()
            return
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
        startReply(at: index, forceSmart: true)
    }

    /// Asks again after an interruption, reusing that reply's web results (no new search).
    private func resume(_ id: UUID) {
        guard streamingID == nil, let index = index(of: id),
              let last = conversations[index].messages.last, last.role == .assistant, last.interrupted == true
        else { return }
        let reuse = last.sources.map { SearchOutcome(results: $0, summary: last.searchSummary) }
        conversations[index].messages.removeLast()
        startReply(at: index, reuseSources: reuse)
    }

    private func startReply(at index: Int, reuseSources: SearchOutcome? = nil, forceSmart: Bool = false) {
        let id = conversations[index].id
        let history = conversations[index].messages.filter { !$0.isError && !$0.content.isEmpty }
        let reply = ChatMessage(role: .assistant, content: "")
        conversations[index].messages.append(reply)
        conversations[index].updatedAt = Date()
        streamingID = id
        userStopped = false
        backgroundedDuringStream = !isActive
        save()
        askNotificationPermissionOnce()

        streamTask = Task {
            await self.stream(
                history: history, conversationID: id, replyID: reply.id,
                reuseSources: reuseSources, forceSmart: forceSmart
            )
        }
    }

    /// Called from the scene phase. Going to the background asks iOS for extra time; coming back
    /// resumes a reply that was cut off.
    func sceneChanged(active: Bool) {
        isActive = active
        if active {
            endBackgroundTask()
            if let id = resumeID, streamingID == nil {
                resumeID = nil
                resume(id)
            }
            Task {
                await RemoteConfig.refresh()
                await refreshStatus()
            }
        } else if streamingID != nil {
            backgroundedDuringStream = true
            beginBackgroundTask()
        }
    }

    private func beginBackgroundTask() {
        #if canImport(UIKit)
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Qwen reply") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
        #endif
    }

    private func endBackgroundTask() {
        #if canImport(UIKit)
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
        #endif
    }

    private func askNotificationPermissionOnce() {
        let key = "askedNotifications"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// "Qwen replied" when a reply finishes while you're in another app.
    private func notifyReplied(_ text: String, title: String) {
        let content = UNMutableNotificationContent()
        content.title = "Qwen replied"
        content.subtitle = title
        content.body = String(text.prefix(140))
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func stop() {
        userStopped = true
        resumeID = nil
        streamTask?.cancel()
    }

    private func stream(
        history: [ChatMessage], conversationID: UUID, replyID: UUID, reuseSources: SearchOutcome?,
        forceSmart: Bool = false, allowBrain: Bool = true
    ) async {
        let started = Date()
        var usedBrain = false
        var firstToken: Date?
        var pieces = 0
        var timings: LlamaClient.StreamChunk.Timings?
        // Detailed and Research asks skip the instant sources and go to the full answer.
        let wantsDepth = history.last(where: { $0.role == .user })?.detailed == true
        // What the instant sources (weather, ESPN, holidays…) look at. A reaction or a question
        // about the last answer ("that's it", "why?") is answered from the chat, never looked up.
        // The latest message wins; only when it matches no source by itself does a follow-up
        // ("what about tomorrow?") carry the topic of the question before it, and only to the
        // source that question went to.
        let asks = history.filter { $0.role == .user }.map(\.content)
        let turn = Turns.kind(of: history)
        let latest: String? = turn == .reaction || turn == .aboutLast ? nil : asks.last
        var weatherAsk = latest.flatMap { Weather.ask(in: $0) }
        var playerAsk = latest.flatMap { Sports.playerAsk(in: $0) }
        var sportsAsk = latest.flatMap { Sports.ask(in: $0) }
        if weatherAsk == nil, playerAsk == nil, sportsAsk == nil, turn == .followUp, asks.count >= 2 {
            let before = asks[asks.count - 2]
            let joined = before + "\n" + asks[asks.count - 1]
            if Weather.ask(in: before) != nil {
                weatherAsk = Weather.ask(in: joined)
            } else if Sports.playerAsk(in: before) != nil {
                playerAsk = Sports.playerAsk(in: joined)
            } else if Sports.ask(in: before) != nil {
                sportsAsk = Sports.ask(in: joined)
            }
        }
        // Weather comes straight from Open-Meteo, without the Mac. Retry skips these instant
        // sources and asks the model.
        if reuseSources == nil, !forceSmart, !wantsDepth, let ask = weatherAsk {
            activity = "Checking the forecast…"
            if let weather = await Weather.answer(ask), !Task.isCancelled {
                setModel("WEATHER", replyID: replyID, in: conversationID)
                setSearch(note: nil, sources: [weather.source], replyID: replyID, in: conversationID)
                append(weather.text, to: replyID, in: conversationID)
                finish(replyID: replyID, in: conversationID)
                return
            }
        }
        // One player's line from ESPN's box scores, with the game it was in.
        if reuseSources == nil, !forceSmart, !wantsDepth, RemoteConfig.current.espn != false, let ask = playerAsk {
            activity = "Checking ESPN…"
            if let line = await Sports.playerAnswer(ask), !Task.isCancelled {
                setModel("ESPN", replyID: replyID, in: conversationID)
                setSearch(note: nil, sources: [line.source], replyID: replyID, in: conversationID)
                append(line.text, to: replyID, in: conversationID)
                finish(replyID: replyID, in: conversationID)
                return
            }
        }
        // Scores come straight from ESPN (no Mac needed).
        if reuseSources == nil, !forceSmart, !wantsDepth, RemoteConfig.current.espn != false, let ask = sportsAsk {
            activity = "Checking ESPN…"
            if let scores = await Sports.answer(ask), !Task.isCancelled {
                setModel("ESPN", replyID: replyID, in: conversationID)
                setSearch(note: nil, sources: [scores.source], replyID: replyID, in: conversationID)
                append(scores.text, to: replyID, in: conversationID)
                finish(replyID: replyID, in: conversationID)
                return
            }
        }
        // Currency, dictionary, holidays, TV, music, Wikipedia: free sources, no Mac needed.
        if reuseSources == nil, !forceSmart, !wantsDepth, let question = latest {
            activity = "Looking it up…"
            if let instant = await Instant.answer(question), !Task.isCancelled {
                setModel(instant.label, replyID: replyID, in: conversationID)
                setSearch(note: nil, sources: [instant.source], replyID: replyID, in: conversationID)
                append(instant.text, to: replyID, in: conversationID)
                finish(replyID: replyID, in: conversationID)
                return
            }
            activity = nil
        }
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
            // With the brain installed on the Mac, it does the searching, model choice and prompt;
            // otherwise the app does it all here.
            let request: URLRequest
            if allowBrain, brainOnline, RemoteConfig.current.brain != false {
                usedBrain = true
                activity = "Thinking…"
                request = try LlamaClient.brainRequest(
                    history: history, away: usingAway, forceSmart: forceSmart, reuse: reuseSources
                )
            } else {
                var searchContext: String?
                var sources = reuseSources?.results
                var summary = reuseSources?.summary
                var upcoming = false
                // Reactions and questions about the last answer are answered from the chat.
                let kind = Turns.kind(of: history)
                let talking = kind == .reaction || kind == .aboutLast
                if sources == nil, WebSearch.autoEnabled, !talking,
                   let query = SearchDecision.searchQuestion(from: history, kind: kind) {
                    activity = "Thinking…"
                    if await SearchDecision.needsSearch(query, away: usingAway) {
                        activity = "Searching the web…"
                        do {
                            let outcome = try await WebSearch.search(question: query, away: usingAway)
                            upcoming = outcome.plan == .upcoming
                            sources = outcome.results
                            summary = outcome.summary
                            if sources?.isEmpty == true {
                                setSearch(note: "No web results found.", sources: nil, replyID: replyID, in: conversationID)
                            }
                        } catch {
                            setSearch(note: error.localizedDescription, sources: nil, replyID: replyID, in: conversationID)
                        }
                    }
                    try Task.checkCancellation()
                }
                if let sources, !sources.isEmpty {
                    searchContext = WebSearch.context(
                        for: sources, summary: summary, upcoming: upcoming,
                        detailed: history.last(where: { $0.role == .user })?.detailed == true
                    )
                    setSearch(note: nil, sources: sources, replyID: replyID, in: conversationID)
                    setSummary(summary, replyID: replyID, in: conversationID)
                    activity = "Reading results…"
                } else {
                    activity = nil
                }
                // Fast 4B for short, simple messages; smart 9B for the rest (and whenever the 4B is down).
                let pageText = sources?.contains { $0.content?.isEmpty == false } ?? false
                var tier = forceSmart
                    ? ModelTier.smart
                    : ModelRouter.tier(for: history, searched: searchContext != nil, pageText: pageText)
                if tier == .fast && !fastOnline { tier = .smart }
                setModel(Self.label(for: tier == .fast ? fastModelID : modelID), replyID: replyID, in: conversationID)
                request = try LlamaClient.chatRequest(
                    history: history, away: usingAway, tier: tier, searchContext: searchContext
                )
            }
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
                if let meta = chunk.qwen {
                    applyBrain(meta, replyID: replyID, in: conversationID)
                    if let error = meta.error { throw LlamaError.http(500, error) }
                }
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
        } catch {
            // The brain didn't answer (not installed yet, restarting, updating): do it here instead.
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            if usedBrain, firstToken == nil, !cancelled, !Task.isCancelled {
                brainOnline = false
                setSearch(note: nil, sources: nil, replyID: replyID, in: conversationID)
                await stream(
                    history: history, conversationID: conversationID, replyID: replyID,
                    reuseSources: reuseSources, forceSmart: forceSmart, allowBrain: false
                )
                return
            }
            handle(error, replyID: replyID, in: conversationID)
        }
        finish(replyID: replyID, in: conversationID)
    }

    /// After the first reply, the fast model names the chat in a few words, unless it was renamed.
    private func nameChat(_ conversationID: UUID) {
        guard let index = index(of: conversationID) else { return }
        let messages = conversations[index].messages
        guard messages.count == 2, messages[1].role == .assistant, !messages[1].isError,
              let first = messages.first, first.role == .user,
              conversations[index].title == String(first.content.prefix(40))
        else { return }
        let away = usingAway
        Task {
            let system = "Write a title for a chat that starts with this message: 2 to 5 words, title case, "
                + "no quotes, no punctuation at the end. Reply with only the title."
            guard var title = await LlamaClient.complete(
                system: system, user: String(first.content.prefix(300)), maxTokens: 16, away: away
            ) else { return }
            title = title.components(separatedBy: .newlines).first ?? title
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`.*# ").union(.whitespaces))
            guard title.count >= 2, title.count <= 50, let index = self.index(of: conversationID),
                  conversations[index].title == String(first.content.prefix(40))
            else { return }
            conversations[index].title = title
            save()
        }
    }

    /// What the brain reports before the reply: progress, the model it picked, the sources it used.
    private func applyBrain(_ meta: LlamaClient.BrainMeta, replyID: UUID, in conversationID: UUID) {
        if let text = meta.activity { activity = text }
        if let model = meta.model {
            activity = nil
            setModel(model, replyID: replyID, in: conversationID)
            setSearch(note: meta.note, sources: meta.sources?.isEmpty == false ? meta.sources : nil,
                      replyID: replyID, in: conversationID)
            setSummary(meta.summary, replyID: replyID, in: conversationID)
        }
    }

    /// Sorts out how a reply ended early: the Stop button, the app going to the background, or a real error.
    private func handle(_ error: Error, replyID: UUID, in conversationID: UUID) {
        let urlError = error as? URLError
        let cancelled = error is CancellationError || urlError?.code == .cancelled
        if userStopped && cancelled { return }
        if backgroundedDuringStream && (cancelled || urlError != nil) {
            markInterrupted(replyID: replyID, in: conversationID)
            resumeID = conversationID
            return
        }
        if cancelled { return }
        if let urlError {
            let hint = ServerSettings.hasAwayURL
                ? "Is the server running, and is Tailscale on?"
                : "Is the server running, and are you on home Wi-Fi?"
            markError("Can't reach your Mac (\(urlError.localizedDescription)). \(hint)", replyID: replyID, in: conversationID)
            status = .offline
        } else {
            markError(error.localizedDescription, replyID: replyID, in: conversationID)
        }
    }

    private func markInterrupted(replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].interrupted = true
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

    private func setModel(_ label: String, replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].model = label
    }

    private func setSummary(_ summary: String?, replyID: UUID, in conversationID: UUID) {
        guard let index = index(of: conversationID),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID })
        else { return }
        conversations[index].messages[messageIndex].searchSummary = summary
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
           let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == replyID }) {
            let message = conversations[index].messages[messageIndex]
            if message.content.isEmpty && message.interrupted != true {
                conversations[index].messages[messageIndex].content = "(stopped)"
                conversations[index].messages[messageIndex].isError = true
            } else if !isActive && !message.isError && message.interrupted != true {
                notifyReplied(message.content, title: conversations[index].title)
            }
            conversations[index].updatedAt = Date()
        }
        streamingID = nil
        streamTask = nil
        activity = nil
        endBackgroundTask()
        save()
        nameChat(conversationID)
        // Cut off while away but the app is already back: pick it up now.
        if isActive, let id = resumeID {
            resumeID = nil
            resume(id)
        }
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
