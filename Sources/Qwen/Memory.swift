import Foundation

/// Things you've asked Qwen to remember, kept on the phone. They go to the model with every
/// question, and your city is used for the weather. In chat: "remember I live in Los Angeles",
/// "remember my team is the Knicks", "forget the Knicks", "what do you remember?".
enum Memory {
    static let factsKey = "memoryFacts"
    static let cityKey = "memoryCity"

    static var facts: [String] {
        get { UserDefaults.standard.stringArray(forKey: factsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: factsKey) }
    }

    static var city: String {
        get { UserDefaults.standard.string(forKey: cityKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: cityKey) }
    }

    /// The lines added to the model's instructions, or nil when there's nothing to remember.
    static var promptLine: String? {
        var lines = facts
        if !city.isEmpty { lines.insert("Lives in \(city).", at: 0) }
        guard !lines.isEmpty else { return nil }
        return "About the user (they asked you to remember this; use it only when it helps): "
            + lines.map { "- \($0)" }.joined(separator: " ")
    }

    /// A reply when the message is a memory command, else nil (an ordinary question).
    static func command(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        if ["what do you remember", "what do you know about me", "what have you remembered", "show memory"]
            .contains(where: { lower.hasPrefix($0) }) {
            var lines = facts.map { "- \($0)" }
            if !city.isEmpty { lines.insert("- You live in \(city)", at: 0) }
            return lines.isEmpty
                ? "Nothing yet. Say \"remember …\" and I'll keep it."
                : "Here's what I remember:\n\n" + lines.joined(separator: "\n")
        }

        if lower == "forget everything" || lower == "forget all" || lower == "clear memory" {
            facts = []
            city = ""
            return "Done, I've forgotten everything."
        }

        if let range = lower.range(of: #"^(please )?forget( about| that)? "#, options: .regularExpression) {
            let target = String(lower[range.upperBound...]).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            guard !target.isEmpty else { return nil }
            var removed = facts.filter { $0.lowercased().contains(target) }
            facts.removeAll { $0.lowercased().contains(target) }
            if !city.isEmpty, city.lowercased().contains(target) || target.contains("where i live") || target.contains("my city") {
                removed.append("you live in \(city)")
                city = ""
            }
            return removed.isEmpty
                ? "I didn't have anything about \"\(target)\"."
                : "Forgotten: " + removed.joined(separator: "; ") + "."
        }

        if let range = lower.range(of: #"^(please )?(remember|note|save)( that)? "#, options: .regularExpression) {
            let start = trimmed.index(trimmed.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.upperBound))
            var fact = String(trimmed[start...]).trimmingCharacters(in: .whitespaces)
            fact = fact.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
            guard !fact.isEmpty else { return nil }
            if let place = Self.place(in: fact) {
                city = place
                return "Got it, you live in \(place). I'll use it for the weather."
            }
            // "I" from the user reads better to the model as "The user".
            let stored = fact.prefix(1).uppercased() + fact.dropFirst()
            if !facts.contains(where: { $0.caseInsensitiveCompare(stored) == .orderedSame }) {
                facts.append(stored)
            }
            return "Got it, I'll remember that."
        }
        return nil
    }

    /// "I live in Los Angeles" / "my city is Chicago" / "I'm in Austin, TX" → the place.
    static func place(in text: String) -> String? {
        let pattern = #"(?i)^(i live in|i'm in|i am in|i'm based in|my city is|my location is|i'm from|i live near)\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 2), in: text)
        else { return nil }
        let place = text[range].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return place.isEmpty ? nil : place
    }
}
