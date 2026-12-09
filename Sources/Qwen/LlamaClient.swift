import Foundation
import SwiftUI

/// Whether the server on the Mac answers, and with the right key.
enum ServerStatus: Sendable {
    case unknown, online, loading, starting, stopped, offline, unauthorized

    var label: String {
        switch self {
        case .unknown: "Checking…"
        case .online: "Connected"
        case .loading: "Model is loading"
        case .starting: "Starting server…"
        case .stopped: "Server stopped"
        case .offline: "Can't reach your Mac"
        case .unauthorized: "Wrong key"
        }
    }

    var color: Color {
        switch self {
        case .unknown: .gray
        case .online: .green
        case .loading, .starting: .yellow
        case .stopped: .gray
        case .offline: .red
        case .unauthorized: .orange
        }
    }
}

enum LlamaError: LocalizedError {
    case noServer
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .noServer:
            "Set your Mac's address in Settings."
        case .http(401, _):
            "Wrong key. Paste the key from ~/models/key.txt in Settings."
        case .http(503, _):
            "The model is still loading on your Mac. Try again in a moment."
        case let .http(code, body):
            "Server error \(code). \(body.prefix(300))"
        }
    }
}

/// What the control helper on the Mac reports about the server's LaunchAgent.
struct ControlState: Decodable, Sendable {
    let loaded: Bool
    let running: Bool
}

enum ControlAction: String, Sendable {
    case start, stop, restart
}

/// Talks to llama-server's OpenAI-style API, and to the control helper (mac/control.js).
enum LlamaClient {
    /// nil when the helper isn't installed or can't be reached.
    static func controlState(away: Bool) async -> ControlState? {
        guard let url = ServerSettings.controlEndpoint("/status", away: away) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        authorize(&request)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONDecoder().decode(ControlState.self, from: data)
    }

    static func control(_ action: ControlAction, away: Bool) async throws {
        guard let url = ServerSettings.controlEndpoint("/" + action.rawValue, away: away) else {
            throw LlamaError.noServer
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        authorize(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 {
            throw LlamaError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
    }

    struct UpdateResult: Decodable, Sendable {
        let ok: Bool?
        let updated: [String]?
        let skipped: [String]?
        let brainVersion: String?
    }

    /// "Update Mac now": the helper runs the updater and says what changed.
    static func updateMac(away: Bool) async throws -> UpdateResult {
        guard let url = ServerSettings.controlEndpoint("/update", away: away) else { throw LlamaError.noServer }
        var request = URLRequest(url: url, timeoutInterval: 150)
        request.httpMethod = "POST"
        authorize(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw LlamaError.http(code, String(data: data, encoding: .utf8) ?? "") }
        return try JSONDecoder().decode(UpdateResult.self, from: data)
    }

    /// 👎: sends the question and answer to the brain, which saves them with what it did.
    /// Returns the brain's trace as readable lines (empty if the brain had none).
    static func sendFeedback(question: String, answer: String, model: String?, away: Bool) async throws -> [String] {
        guard let url = ServerSettings.brainEndpoint("/feedback", away: away) else { throw LlamaError.noServer }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "question": question, "answer": answer, "model": model ?? "",
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LlamaError.http(0, "") }
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let trace = body["trace"] as? [String: Any]
        else { return [] }
        return trace.keys.sorted().compactMap { key in
            guard let value = trace[key], !(value is NSNull) else { return nil }
            if let list = value as? [Any] { return "\(key): " + list.map { "\($0)" }.joined(separator: ", ") }
            if let nested = value as? [String: Any] {
                return "\(key): " + nested.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ")
            }
            return "\(key): \(value)"
        }
    }

    /// The brain on the Mac answers /health (it isn't there until the Mac installer has run).
    static func brainOnline(away: Bool) async -> Bool {
        guard let url = ServerSettings.brainEndpoint("/health", away: away) else { return false }
        var request = URLRequest(url: url, timeoutInterval: away ? 5 : 3)
        authorize(&request)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// A chat request to the brain: the history plus the search keys, which stay on the phone and
    /// travel only with each request.
    static func brainRequest(
        history: [ChatMessage], away: Bool, forceSmart: Bool, reuse: SearchOutcome?
    ) throws -> URLRequest {
        struct Reuse: Encodable {
            let sources: [SearchResult]
            let summary: String?
        }
        struct Options: Encodable {
            let searchAuto: Bool
            let searchAlways: Bool
            let forceSmart: Bool
            let detailed: Bool
            let research: Bool
            let city: String
            /// The phone's time zone (minutes east of UTC), so "tonight" means the same on the Mac.
            let tz: Int
            let config: Engine.Config
            let lines: [String]
            let rules: [String]
            let systemPrompt: String
            let reuse: Reuse?
        }
        struct Body: Encodable {
            let messages: [RequestBody.Message]
            let qwen: Options
            var stream = true
        }
        guard let url = ServerSettings.brainEndpoint("/v1/chat/completions", away: away) else {
            throw LlamaError.noServer
        }
        var request = URLRequest(url: url, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        for provider in SearchProvider.allCases {
            let key = WebSearch.key(for: provider)
            if !key.isEmpty {
                let name = provider == .you ? "You" : provider.label
                request.setValue(key, forHTTPHeaderField: "X-\(name)-Key")
            }
        }
        request.setValue(WebSearch.provider.rawValue, forHTTPHeaderField: "X-Search-Provider")
        let body = Body(
            messages: history.map { .init(role: $0.role.rawValue, content: $0.content) },
            qwen: Options(
                searchAuto: WebSearch.autoEnabled, searchAlways: WebSearch.alwaysEnabled, forceSmart: forceSmart,
                detailed: history.last(where: { $0.role == .user })?.detailed == true,
                research: history.last(where: { $0.role == .user })?.research == true,
                city: Memory.city,
                tz: Engine.tz, config: .current,
                lines: RemoteConfig.current.systemLines ?? [], rules: RemoteConfig.current.answerRules ?? [],
                systemPrompt: [Memory.promptLine, ServerSettings.systemPrompt]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n"),
                reuse: reuse.map { Reuse(sources: $0.results, summary: $0.summary) }
            )
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// /v1/models needs the key, so it also tells a wrong key apart from a dead server.
    static func status(away: Bool, tier: ModelTier = .smart) async -> ServerStatus {
        guard let url = ServerSettings.endpoint("/v1/models", away: away, tier: tier) else { return .offline }
        var request = URLRequest(url: url, timeoutInterval: away ? 6 : 3)
        authorize(&request)
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .offline }
            switch http.statusCode {
            case 200: return .online
            case 401: return .unauthorized
            case 503: return .loading
            default: return .offline
            }
        } catch {
            return .offline
        }
    }

    /// The loaded model's file name, from /v1/models.
    static func modelID(away: Bool, tier: ModelTier = .smart) async -> String? {
        struct Response: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]?
        }
        guard let url = ServerSettings.endpoint("/v1/models", away: away, tier: tier) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        authorize(&request)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let decoded = try? JSONDecoder().decode(Response.self, from: data)
        else { return nil }
        return decoded.data?.first?.id
    }

    static func authorize(_ request: inout URLRequest) {
        let key = ServerSettings.apiKey
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    /// A streaming chat request: the engine's instructions (today's date, the answer style, the
    /// turn, Memory and your own instructions), then the history, with any search results in
    /// front of the latest question.
    static func chatRequest(
        history: [ChatMessage], away: Bool, tier: ModelTier = .smart, turn: String = "new", searchContext: String? = nil
    ) throws -> URLRequest {
        guard let url = ServerSettings.endpoint("/v1/chat/completions", away: away, tier: tier) else {
            throw LlamaError.noServer
        }
        let detailed = history.last(where: { $0.role == .user })?.detailed == true
        let engine = Engine.shared
        // The instructions and the chat so far stay the same between messages (the model reuses what
        // it read); the search results and the turn's note go with the latest message, where a small
        // model weighs them most.
        var messages: [RequestBody.Message] = [.init(role: "system", content: engine.systemPrompt())]
        messages += engine.trimHistory(history, tier: tier).map { .init(role: $0.role, content: $0.content) }
        if let last = messages.indices.last, messages[last].role == "user" {
            let note = engine.turnNote(turn: turn, detailed: detailed)
            if searchContext != nil || note != nil {
                messages[last] = .init(role: "user", content: engine.lastMessage(
                    content: messages[last].content, context: searchContext, note: note
                ))
            }
        }

        var request = URLRequest(url: url, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        request.httpBody = try JSONEncoder().encode(RequestBody(messages: messages))
        return request
    }

    static func complete(system: String, user: String, maxTokens: Int, away: Bool) async -> String? {
        if let answer = await complete(system: system, user: user, maxTokens: maxTokens, away: away, tier: .fast) {
            return answer
        }
        return await complete(system: system, user: user, maxTokens: maxTokens, away: away, tier: .smart)
    }

    private static func complete(
        system: String, user: String, maxTokens: Int, away: Bool, tier: ModelTier
    ) async -> String? {
        struct Body: Encodable {
            let messages: [RequestBody.Message]
            var model = "local"
            let max_tokens: Int
            var temperature = 0.0
            var stream = false
        }
        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
            }
            let choices: [Choice]?
        }
        guard let url = ServerSettings.endpoint("/v1/chat/completions", away: away, tier: tier) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: tier == .fast ? 15 : 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        let body = Body(
            messages: [.init(role: "system", content: system), .init(role: "user", content: user)],
            max_tokens: maxTokens
        )
        guard let encoded = try? JSONEncoder().encode(body) else { return nil }
        request.httpBody = encoded
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(Response.self, from: data)
        else { return nil }
        return decoded.choices?.first?.message?.content
    }

    /// What one "data: {...}" line of the stream carries: a text piece, and/or (in the last one) timings.
    static func parse(line: String) -> StreamChunk? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StreamChunk.self, from: data)
    }

    struct RequestBody: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }

        var model = "local"
        let messages: [Message]
        var stream = true
        /// The server reuses what it already read of the same instructions and chat.
        var cache_prompt = true
    }

    /// Progress and choices the brain reports in its stream before the model's reply.
    struct BrainMeta: Decodable, Sendable {
        let activity: String?
        let model: String?
        let sources: [SearchResult]?
        let summary: String?
        let note: String?
        let error: String?
    }

    struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }

            let delta: Delta?
        }

        /// llama-server adds these to the last chunk.
        struct Timings: Decodable {
            let predictedN: Int?
            let predictedMs: Double?
            let predictedPerSecond: Double?
            let promptMs: Double?

            enum CodingKeys: String, CodingKey {
                case predictedN = "predicted_n"
                case predictedMs = "predicted_ms"
                case predictedPerSecond = "predicted_per_second"
                case promptMs = "prompt_ms"
            }
        }

        let choices: [Choice]?
        let timings: Timings?
        /// Extra lines from the brain on the Mac.
        let qwen: BrainMeta?

        var text: String? { choices?.first?.delta?.content }
    }
}
