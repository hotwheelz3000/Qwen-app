import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// One chat: messages, and the input bar with Send / Stop.
struct ChatView: View {
    let conversationID: UUID

    @Environment(ChatStore.self) private var store
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private let bottomID = "bottom"

    var body: some View {
        let conversation = store.conversation(conversationID)
        let messages = conversation?.messages ?? []
        let isStreaming = store.streamingID == conversationID

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(messages) { message in
                        MessageBubble(message: message, isWaiting: isStreaming && message.id == messages.last?.id)
                            .id(message.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(bottomID)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
            .onChange(of: messages.last?.content) { proxy.scrollTo(bottomID, anchor: .bottom) }
            .onChange(of: messages.count) { proxy.scrollTo(bottomID, anchor: .bottom) }
        }
        .safeAreaInset(edge: .bottom) {
            inputBar(isStreaming: isStreaming)
        }
        .navigationTitle(conversation?.title ?? "Chat")
        .onAppear {
            if messages.isEmpty { inputFocused = true }
        }
    }

    private func inputBar(isStreaming: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 20))
                .focused($inputFocused)

            if isStreaming {
                Button {
                    store.stop()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 32))
                }
                .accessibilityLabel("Stop")
            } else {
                Button {
                    store.send(draft, in: conversationID)
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.streamingID != nil)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    /// True while this is the reply being streamed and nothing has arrived yet.
    let isWaiting: Bool

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 40) }
            Group {
                if message.content.isEmpty && isWaiting {
                    ProgressView()
                        .accessibilityLabel("Waiting for reply")
                } else {
                    Text(Self.render(message.content))
                        .textSelection(.enabled)
                }
            }
            .padding(12)
            .foregroundStyle(isUser ? Color.white : (message.isError ? Color.red : Color.primary))
            .background(
                isUser ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                in: RoundedRectangle(cornerRadius: 16)
            )
            #if canImport(UIKit)
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = message.content
                }
            }
            #endif
            if !isUser { Spacer(minLength: 40) }
        }
    }

    /// Bold, italics, `code` and links; line breaks kept.
    static func render(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
