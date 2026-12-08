import AVFoundation
import Foundation
import Speech

/// Reads replies out loud. One reply at a time; tapping the same reply again stops it.
@MainActor @Observable
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    /// The message being read right now.
    private(set) var speakingID: UUID?
    private let synth = AVSpeechSynthesizer()

    override private init() {
        super.init()
        synth.delegate = self
    }

    func toggle(_ message: ChatMessage) {
        if speakingID == message.id {
            stop()
            return
        }
        synth.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: Self.plain(message.content))
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingID = message.id
        synth.speak(utterance)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        speakingID = nil
    }

    /// Markdown symbols read out as words otherwise ("asterisk asterisk").
    static func plain(_ text: String) -> String {
        var out = text
        for (pattern, replacement) in [
            (#"```[\s\S]*?```"#, " code block. "),
            (#"`([^`]*)`"#, "$1"),
            (#"\*\*([^*]+)\*\*"#, "$1"),
            (#"\*([^*]+)\*"#, "$1"),
            (#"(?m)^#{1,6}\s*"#, ""),
            (#"(?m)^\s*[-*•]\s+"#, ""),
            (#"\[([^\]]+)\]\([^)]+\)"#, "$1"),
        ] {
            out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return out
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    private func finished() {
        if !synth.isSpeaking { speakingID = nil }
    }
}

/// Speech to text for the message box, on the phone (Apple's speech recognizer).
@MainActor @Observable
final class Dictation {
    private(set) var isRecording = false
    private(set) var error: String?

    private var session: RecognitionSession?
    /// Bumped on every start and stop. Words that arrive late, from a session already stopped
    /// (for example after Send), are dropped instead of refilling the message box.
    private var generation = 0

    /// Starts listening and calls `onText` with the words so far; a second tap stops.
    func toggle(onText: @escaping @MainActor (String) -> Void) async {
        if isRecording {
            stop()
            return
        }
        error = nil
        guard await Self.speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            error = "Allow Microphone and Speech Recognition for Qwen in Settings."
            return
        }
        do {
            let session = RecognitionSession()
            generation += 1
            let current = generation
            try session.start { [weak self] text, done in
                Task { @MainActor in
                    guard let self, self.generation == current, self.isRecording else { return }
                    if let text { onText(text) }
                    if done { self.stop() }
                }
            }
            self.session = session
            isRecording = true
        } catch {
            self.error = "Couldn't start the microphone."
            stop()
        }
    }

    func stop() {
        generation += 1
        session?.stop()
        session = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
}

/// The audio engine and recognizer, kept off the main actor: the microphone tap and the
/// recognizer's callback run on background threads.
private final class RecognitionSession: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    func start(onResult: @escaping @Sendable (String?, Bool) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw URLError(.cannotConnectToHost)
        }
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)

        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
        task = recognizer.recognitionTask(with: request) { result, error in
            onResult(result?.bestTranscription.formattedString, error != nil || result?.isFinal == true)
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request.endAudio()
        task?.cancel()
        task = nil
    }
}
