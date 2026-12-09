import Foundation

/// What kind of message the latest one is, given the chat before it. Mirrors turnKindByRules in
/// mac/brain.js (which also asks the fast model); this copy is used when the Mac brain is off.
///
///   reaction    a comment on the last answer ("that's it?", "wow", "lol"): no search
///   aboutLast   a question the chat already answers ("why?", "who won?"): no search
///   followUp    needs new info on the same topic ("what about tomorrow?"): search, joined
///   new         a different subject: search on its own
enum Conversation {
    enum Kind { case reaction, aboutLast, followUp, new }

    private static let reaction = #"(?i)^(that'?s (it|all|crazy|wild|cool|nice|great|good|funny|sad)|is that (it|all|right|true)|really|wow|whoa|nice|cool|ok(ay)?|lol|lmao|haha+|damn|dang|crazy|wild|interesting|no way|for real|fr|seriously|got it|thanks?( you)?|thank you|thx|great|awesome|perfect|bet|word|facts|true|hmm+|oh+|ah+|yikes|sheesh|ugh|nah|yep|yup|yes|no)\b[\s.!?]*$"#
    private static let aboutLast = #"(?i)^(why|how come|how|which|who|what do you mean|what does that mean|huh|wait)\b"#
    private static let followUpStarts = [
        "what about", "how about", "and ", "also", "more", "from the", "from ", "on the web", "search",
        "look it up", "same", "that", "this", "it ", "them", "those", "why", "really", "source", "where",
    ]

    static func kind(of history: [ChatMessage]) -> Kind {
        guard history.contains(where: { $0.role == .assistant }),
              let last = history.last(where: { $0.role == .user })?.content.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return .new }
        if last.range(of: reaction, options: .regularExpression) != nil { return .reaction }
        let words = last.split(whereSeparator: \.isWhitespace)
        let namesSubject = SearchDecision.site(in: last) != nil || words.dropFirst().contains { word in
            guard let first = word.first, first.isUppercase, word.count > 1 else { return false }
            return word != "I" && !word.hasPrefix("I'")
        }
        if !namesSubject, words.count <= 3, last.range(of: aboutLast, options: .regularExpression) != nil {
            return .aboutLast
        }
        let lower = last.lowercased()
        if !namesSubject, words.count <= 4 || (words.count <= 10 && followUpStarts.contains { lower.hasPrefix($0) }) {
            return .followUp
        }
        return .new
    }
}
