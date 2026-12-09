import Foundation
import JavaScriptCore

/// The Qwen engine (mac/engine.js), run on the phone with JavaScriptCore: every decision about a
/// question (what kind of message, which source answers it, how to search, how to rank, what the
/// model is told) comes from the same file the Mac brain runs, so the two can't disagree.
///
/// The app carries a built-in copy (EngineSource.swift, generated from mac/engine.js at build
/// time) and checks GitHub for a newer one when it opens; a downloaded copy is used only if it is
/// newer, speaks the same API and passes its own self-test, so most fixes arrive without a build.
final class Engine: @unchecked Sendable {
    static let shared = Engine()

    static let api = 1
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/engine.js")!

    private let lock = NSLock()
    private var context: JSContext?
    private(set) var version = 0
    /// The source of the engine in use, so a changed copy on GitHub is noticed even when its
    /// version number wasn't bumped.
    private var source = ""

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("engine.js")
    }

    /// Loads the engine ahead of the first question (called at launch, off the main thread).
    static func warmUp() {
        _ = shared.version
    }

    private init() {
        var best = Self.load(EngineSource.embedded)
        var text = EngineSource.embedded
        if let url = Self.cacheURL, let cachedText = try? String(contentsOf: url, encoding: .utf8),
           let cached = Self.load(cachedText), cached.version > (best?.version ?? 0) {
            best = cached
            text = cachedText
        }
        context = best?.context
        version = best?.version ?? 0
        source = text
    }

    /// Calls Engine[name] with a JSON array of arguments and hands back its result as JSON.
    private static let bridge = """
    globalThis.__call = function (name, json) {
      var args = JSON.parse(json);
      var result = Engine[name].apply(null, args);
      return JSON.stringify(result === undefined ? null : result);
    };
    """

    /// Evaluates an engine source in a fresh context; nil if it fails, speaks another API or fails its self-test.
    private static func load(_ source: String) -> (context: JSContext, version: Int)? {
        guard let context = JSContext() else { return nil }
        context.evaluateScript(source)
        let failed = context.exception != nil
        context.evaluateScript(bridge)
        guard !failed,
              context.evaluateScript("Engine.API")?.toInt32() == Int32(api),
              context.evaluateScript("Engine.selfTest()")?.toBool() == true,
              let version = context.evaluateScript("Engine.VERSION")?.toInt32(), version > 0
        else { return nil }
        context.exceptionHandler = { _, value in
            print("engine error: \(value?.toString() ?? "?")")
        }
        return (context, Int(version))
    }

    /// Checks GitHub for a newer engine; keeps it (and switches to it) if it's newer and passes its self-test.
    static func refresh() async {
        var request = URLRequest(url: remoteURL, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8),
              text != shared.currentSource,
              let loaded = load(text), loaded.version >= shared.version
        else { return }
        if let url = cacheURL {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        shared.install(loaded.context, version: loaded.version, source: text)
    }

    private func install(_ context: JSContext, version: Int, source: String) {
        lock.lock()
        defer { lock.unlock() }
        self.context = context
        self.version = version
        self.source = source
    }

    private var currentSource: String {
        lock.lock()
        defer { lock.unlock() }
        return source
    }

    /// Calls Engine[name](...args) with JSON in and out. nil if the engine threw.
    func call(_ name: String, json arguments: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let context, let function = context.objectForKeyedSubscript("__call") else { return nil }
        context.exception = nil
        let value = function.call(withArguments: [name, arguments])
        if context.exception != nil { return nil }
        guard let value, !value.isUndefined, !value.isNull else { return nil }
        return value.toString()
    }

    func call<Input: Encodable>(_ name: String, _ input: Input) -> String? {
        guard let data = try? JSONEncoder().encode([input]), let text = String(data: data, encoding: .utf8) else { return nil }
        return call(name, json: text)
    }

    // MARK: Reading a message

    struct Reading: Decodable, Sendable {
        struct WeatherPlan: Decodable, Sendable {
            let place: String?
            let days: [Int]
            let label: String
        }
        struct SportsPlan: Decodable, Sendable {
            let path: String
            let site: String
            let leagueLabel: String
            let team: String?
            let stat: String?
            let offset: Int
            let dayLabel: String
            let next: Bool
            let results: Bool
            let dayNamed: Bool
        }
        struct PlayerPlan: Decodable, Sendable {
            let name: String
            let path: String
            let site: String
            let leagueLabel: String
            let offset: Int
            let dateGiven: Bool
        }
        struct Search: Decodable, Sendable {
            struct Plan: Decodable, Sendable { let type: String }
            let needed: Bool
            let question: String
            let plan: Plan
        }
        let turn: String
        let talk: Bool
        let latest: String
        let route: String
        let weather: WeatherPlan?
        let sports: SportsPlan?
        let player: PlayerPlan?
        let instant: Bool
        let search: Search?
    }

    struct Config: Encodable {
        let pageWords: [String]
        let searchWords: [String]
        let noSearchWords: [String]

        static var current: Config {
            let remote = RemoteConfig.current
            return Config(pageWords: remote.pageWords ?? [], searchWords: remote.searchWords ?? [],
                          noSearchWords: remote.noSearchWords ?? [])
        }
    }

    struct Message: Encodable {
        let role: String
        let content: String
    }

    /// The phone's time zone, in minutes east of UTC (so "tonight" is read where you are).
    static var tz: Int { TimeZone.current.secondsFromGMT() / 60 }
    static var now: Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    static func messages(_ history: [ChatMessage]) -> [Message] {
        history.map { Message(role: $0.role.rawValue, content: $0.content) }
    }

    func understand(history: [ChatMessage], retry: Bool) -> Reading? {
        struct Input: Encodable {
            let messages: [Message]
            let now: Double
            let tz: Int
            let city: String
            let config: Config
            let always: Bool
            let auto: Bool
            let detailed: Bool
            let research: Bool
            let retry: Bool
        }
        let last = history.last(where: { $0.role == .user })
        let input = Input(
            messages: Self.messages(history), now: Self.now, tz: Self.tz, city: Memory.city, config: .current,
            always: WebSearch.alwaysEnabled, auto: WebSearch.autoEnabled, detailed: last?.detailed == true,
            research: last?.research == true, retry: retry
        )
        guard let json = call("understand", input), let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Reading.self, from: data)
    }

    // MARK: Prompts

    /// The model's instructions. They stay word for word the same between messages (so the model
    /// reuses what it read); what changes per message goes in `turnNote`.
    func systemPrompt() -> String {
        struct Input: Encodable {
            let extra: String?
            let lines: [String]
            let now: Double
            let tz: Int
        }
        let extra = [Memory.promptLine, ServerSettings.systemPrompt].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        let input = Input(extra: extra.isEmpty ? nil : extra, lines: RemoteConfig.current.systemLines ?? [],
                          now: Self.now, tz: Self.tz)
        return decodeString(call("systemPrompt", input)) ?? "Today's date is \(Date().formatted(date: .complete, time: .omitted))."
    }

    func searchContext(results: [SearchResult], summary: String?, detailed: Bool, plan: String, research: Bool,
                       tier: ModelTier) -> String? {
        struct Input: Encodable {
            let results: [SearchResult]
            let summary: String?
            let detailed: Bool
            let plan: String
            let research: Bool
            let rules: [String]
            let tier: String
            let now: Double
            let tz: Int
        }
        let input = Input(results: results, summary: summary, detailed: detailed, plan: plan, research: research,
                          rules: RemoteConfig.current.answerRules ?? [], tier: tier == .fast ? "fast" : "smart",
                          now: Self.now, tz: Self.tz)
        return decodeString(call("searchContext", input))
    }

    func pickTier(history: [ChatMessage], searched: Bool, pageText: Bool, plan: String?, detailed: Bool,
                  research: Bool, forceSmart: Bool) -> ModelTier {
        struct Input: Encodable {
            let messages: [Message]
            let searched: Bool
            let pageText: Bool
            let plan: String?
            let detailed: Bool
            let research: Bool
            let forceSmart: Bool
        }
        let input = Input(messages: Self.messages(history), searched: searched, pageText: pageText, plan: plan,
                          detailed: detailed, research: research, forceSmart: forceSmart)
        return decodeString(call("pickTier", input)) == "fast" ? .fast : .smart
    }

    /// What changes per message (a reaction, Detailed), sent with the latest message.
    func turnNote(turn: String, detailed: Bool) -> String? {
        struct Input: Encodable {
            let turn: String
            let detailed: Bool
        }
        return decodeString(call("turnNote", Input(turn: turn, detailed: detailed)))
    }

    /// The latest message as the model gets it: search results in front, the turn's note after.
    func lastMessage(content: String, context: String?, note: String?) -> String {
        struct Input: Encodable {
            let content: String
            let context: String?
            let note: String?
        }
        return decodeString(call("lastMessage", Input(content: content, context: context, note: note))) ?? content
    }

    /// The chat as the model gets it: the last few messages (fewer for the 4B), long old answers cut.
    func trimHistory(_ history: [ChatMessage], tier: ModelTier) -> [Message] {
        struct Input: Encodable {
            let messages: [Message]
            let tier: String
        }
        struct Item: Decodable {
            let role: String
            let content: String
        }
        let input = Input(messages: Self.messages(history), tier: tier == .fast ? "fast" : "smart")
        guard let json = call("trimHistory", input), let data = json.data(using: .utf8),
              let items = try? JSONDecoder().decode([Item].self, from: data), !items.isEmpty
        else { return Self.messages(history) }
        return items.map { Message(role: $0.role, content: $0.content) }
    }

    /// How a search for `question` is remembered: its key, and how long it stays fresh (seconds).
    func cacheInfo(question: String) -> (key: String, seconds: Double)? {
        struct Input: Encodable {
            let question: String
            let now: Double
            let tz: Int
        }
        struct Info: Decodable {
            let key: String
            let ttl: Double
        }
        guard let json = call("cacheInfo", Input(question: question, now: Self.now, tz: Self.tz)),
              let data = json.data(using: .utf8), let info = try? JSONDecoder().decode(Info.self, from: data)
        else { return nil }
        return (info.key, info.ttl / 1000)
    }

    private func decodeString(_ json: String?) -> String? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }

    // MARK: The search, one step at a time

    struct Step: Decodable, Sendable {
        struct Call: Decodable, Sendable {
            struct Options: Decodable, Sendable {
                let news: Bool?
                let site: String?
                let sites: [String]?
                let page: Bool?
                let recent: String?
            }
            let tag: String
            let query: String
            let opts: Options
        }
        struct Outcome: Decodable, Sendable {
            let results: [SearchResult]
            let summary: String?
            let query: String?
            let plan: String?
            let error: String?
        }
        let kind: String
        let activity: String?
        let system: String?
        let user: String?
        let maxTokens: Int?
        let calls: [Call]?
        let url: String?
        let outcome: Outcome?
    }

    private struct State: Decodable { let step: Step }

    /// The first step of a search for `question` (the state is kept as the engine's own JSON).
    func searchStart(question: String, research: Bool) -> String? {
        struct Input: Encodable {
            let question: String
            let now: Double
            let tz: Int
            let city: String
            let research: Bool
            let config: Config
        }
        return call("searchStart", Input(question: question, now: Self.now, tz: Self.tz, city: Memory.city,
                                         research: research, config: .current))
    }

    /// The next step, given what the last one came back with (`result` as JSON).
    func searchNext(state: String, result: String) -> String? {
        call("searchNext", json: "[\(state),\(result),\(Self.now)]")
    }

    static func step(of state: String) -> Step? {
        guard let data = state.data(using: .utf8) else { return nil }
        return (try? JSONDecoder().decode(State.self, from: data))?.step
    }
}
