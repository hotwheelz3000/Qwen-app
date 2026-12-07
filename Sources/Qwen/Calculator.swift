import Foundation

/// Plain arithmetic is worked out exactly in the app instead of by the model:
/// "what's 5-3", "12*8", "15% of 80", "(2+3)^2", "100 / 7".
enum Calculator {
    /// The reply text, e.g. "5 − 3 = **2**", or nil when the message isn't plain math.
    static func answer(_ message: String) -> String? {
        guard let expression = expression(in: message) else { return nil }
        var parser = Parser(text: expression)
        guard let value = parser.parse(), value.isFinite else { return nil }
        return "\(pretty(expression)) = **\(format(value))**"
    }

    /// The bare expression, or nil if anything but math is left after the usual lead-in words.
    static func expression(in message: String) -> String? {
        var text = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["what's", "whats", "what is", "calculate", "compute", "how much is", "solve"] where text.hasPrefix(lead) {
            text = String(text.dropFirst(lead.count))
            break
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ?=!"))
        if text.hasPrefix("the ") { text = String(text.dropFirst(4)) }
        text = text.replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: ",", with: "")
        // "15% of 80" → "15/100*80"
        if let range = text.range(of: #"^\s*([0-9.]+)\s*%\s*of\s*([0-9.]+)\s*$"#, options: .regularExpression) {
            let parts = text[range].components(separatedBy: CharacterSet(charactersIn: "% of")).filter { !$0.isEmpty }
            guard parts.count == 2 else { return nil }
            return "\(parts[0])/100*\(parts[1])"
        }
        text = text.replacingOccurrences(of: " x ", with: " * ")
        let allowed = CharacterSet(charactersIn: "0123456789.+-*/^() ")
        guard !text.isEmpty, text.unicodeScalars.allSatisfy(allowed.contains),
              text.contains(where: \.isNumber),
              text.dropFirst().contains(where: { "+-*/^".contains($0) })
        else { return nil }
        return text
    }

    private static func pretty(_ expression: String) -> String {
        expression.replacingOccurrences(of: "*", with: " × ")
            .replacingOccurrences(of: "/", with: " ÷ ")
            .replacingOccurrences(of: "-", with: " − ")
            .replacingOccurrences(of: "+", with: " + ")
            .replacingOccurrences(of: "^", with: " ^ ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }

    private static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Recursive descent: + − lowest, then × ÷, then ^ (right to left), then unary minus and brackets.
    private struct Parser {
        let chars: [Character]
        var index = 0

        init(text: String) {
            chars = Array(text.filter { $0 != " " })
        }

        mutating func parse() -> Double? {
            guard let value = sum(), index == chars.count else { return nil }
            return value
        }

        private mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let rhs = product() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func product() -> Double? {
            guard var value = power() else { return nil }
            while let op = peek(), op == "*" || op == "/" {
                index += 1
                guard let rhs = power() else { return nil }
                if op == "/" {
                    guard rhs != 0 else { return nil }
                    value /= rhs
                } else {
                    value *= rhs
                }
            }
            return value
        }

        private mutating func power() -> Double? {
            guard let base = unary() else { return nil }
            if peek() == "^" {
                index += 1
                guard let exponent = power() else { return nil }
                return pow(base, exponent)
            }
            return base
        }

        private mutating func unary() -> Double? {
            if peek() == "-" {
                index += 1
                return unary().map { -$0 }
            }
            if peek() == "(" {
                index += 1
                guard let value = sum(), peek() == ")" else { return nil }
                index += 1
                return value
            }
            return number()
        }

        private mutating func number() -> Double? {
            let start = index
            while let c = peek(), c.isNumber || c == "." { index += 1 }
            guard index > start else { return nil }
            return Double(String(chars[start..<index]))
        }

        private func peek() -> Character? {
            index < chars.count ? chars[index] : nil
        }
    }
}
