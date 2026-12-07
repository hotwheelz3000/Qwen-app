import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// A list item; `nested` items (indented two or more spaces) sit under the one before them.
struct Bullet: Hashable {
    var text: String
    var nested: Bool
}

/// The block kinds a model reply is split into for display.
enum MarkdownBlock: Hashable {
    case paragraph(String)
    case heading(Int, String)
    case bullets([Bullet])
    case numbered([String])
    case quote(String)
    case code(language: String, body: String)

    /// Line-based and forgiving: an unclosed ``` (still streaming) shows as code so far.
    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var bullets: [Bullet] = []
        var numbered: [String] = []
        var quote: [String] = []
        var code: [String]?
        var language = ""

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !bullets.isEmpty { blocks.append(.bullets(bullets)) }
            if !numbered.isEmpty { blocks.append(.numbered(numbered)) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            paragraph = []
            bullets = []
            numbered = []
            quote = []
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if var lines = code {
                if line.hasPrefix("```") {
                    blocks.append(.code(language: language, body: lines.joined(separator: "\n")))
                    code = nil
                } else {
                    lines.append(rawLine)
                    code = lines
                }
                continue
            }

            if line.hasPrefix("```") {
                flush()
                language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                code = []
            } else if line.isEmpty {
                flush()
            } else if let level = headingLevel(line) {
                flush()
                blocks.append(.heading(level, String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                if bullets.isEmpty { flush() }
                let indent = rawLine.prefix { $0 == " " || $0 == "\t" }.count
                bullets.append(Bullet(text: String(line.dropFirst(2)), nested: indent >= 2 && !bullets.isEmpty))
            } else if let item = numberedItem(line) {
                if numbered.isEmpty { flush() }
                numbered.append(item)
            } else if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if !bullets.isEmpty || !numbered.isEmpty {
                // A wrapped line continues the last list item.
                if !bullets.isEmpty {
                    bullets[bullets.count - 1].text += " " + line
                } else {
                    numbered[numbered.count - 1] += " " + line
                }
            } else {
                paragraph.append(line)
            }
        }
        if let lines = code {
            blocks.append(.code(language: language, body: lines.joined(separator: "\n")))
        }
        flush()
        return blocks
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).hasPrefix(" ") else { return nil }
        return hashes
    }

    private static func numberedItem(_ line: String) -> String? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return String(rest.dropFirst(2))
    }
}

/// Renders a reply: paragraphs, headings, lists, quotes and code blocks with a copy button.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .paragraph(text):
            Text(Self.inline(text))
                .lineSpacing(5)
        case let .heading(level, text):
            Text(Self.inline(text))
                .font(level <= 2 ? Font.system(size: 20, weight: .bold).width(.expanded) : Theme.title)
                .padding(.top, Theme.space1)
        case let .bullets(items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(item.nested ? "◦" : "•").foregroundStyle(Theme.textFaint)
                        Text(Self.inline(item.text))
                            .lineSpacing(3)
                            .foregroundStyle(item.nested ? Theme.textMuted : Theme.text)
                    }
                    .font(item.nested ? .subheadline : nil)
                    .padding(.leading, item.nested ? 20 : 0)
                    .padding(.top, item.nested ? -3 : 0)
                }
            }
        case let .numbered(items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(format: "%02d", index + 1))
                            .font(Theme.data)
                            .foregroundStyle(Theme.textFaint)
                        Text(Self.inline(item)).lineSpacing(3)
                    }
                }
            }
        case let .quote(text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.tint)
                    .frame(width: 3)
                Text(Self.inline(text))
                    .italic()
                    .foregroundStyle(Theme.textMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .code(language: language, body: codeText):
            CodeBlock(language: language, code: codeText)
        }
    }

    /// Bold, italics, `code` and links inside one block.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

struct CodeBlock: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(Theme.data)
                    .foregroundStyle(Theme.textFaint)
                Spacer()
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = code
                    #endif
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textFaint)
                .frame(minHeight: Theme.controlSize)
                .contentShape(Rectangle())
                .sensoryFeedback(.success, trigger: copied)
            }
            .padding(.horizontal, Theme.space3)

            Divider().overlay(Theme.border)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .padding(Theme.space3)
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }
}
