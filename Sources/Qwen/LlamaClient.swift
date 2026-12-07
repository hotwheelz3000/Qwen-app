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
    static func controlState() async -> ControlState? {
        guard let url = ServerSettings.controlEndpoint("/status") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        authorize(&request)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONDecoder().decode(ControlState.self, from: data)
    }

    static func control(_ action: ControlAction) async throws {
        guard let url = ServerSettings.controlEndpoint("/" + action.rawValue) else { throw LlamaError.noServer }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        authorize(&request)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 {
            throw LlamaError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// /v1/models needs the key, so it also tells a wrong key apart from a dead server.
    static func status() async -> ServerStatus {
        guard let url = ServerSettings.endpoint("/v1/models") else { return .offline }
        var request = URLRequest(url: url, timeoutInterval: 5)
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

    static func authorize(_ request: inout URLRequest) {
        let key = ServerSettings.apiKey
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    /// A streaming chat request with the system prompt (if any) in front of the history.
    static func chatRequest(history: [ChatMessage]) throws -> URLRequest {
        guard let url = ServerSettings.endpoint("/v1/chat/completions") else { throw LlamaError.noServer }
        var messages: [RequestBody.Message] = []
        let system = ServerSettings.systemPrompt
        if !system.isEmpty {
            messages.append(.init(role: "system", content: system))
        }
        messages += history.map { .init(role: $0.role.rawValue, content: $0.content) }

        var request = URLRequest(url: url, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        request.httpBody = try JSONEncoder().encode(RequestBody(messages: messages))
        return request
    }

    /// The text piece in one "data: {...}" line of the stream, if it has one.
    static func piece(fromLine line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data)
        else { return nil }
        return chunk.choices.first?.delta?.content
    }

    struct RequestBody: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }

        var model = "local"
        let messages: [Message]
        var stream = true
    }

    struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }

            let delta: Delta?
        }

        let choices: [Choice]
    }
}
