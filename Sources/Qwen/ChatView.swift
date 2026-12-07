import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// One chat (or the greeting when none is open) with the composer at the bottom.
struct ChatView: View {
    let conversationID: UUID?

    @Environment(ChatStore.self) private var store
    @State private var draft = ""
    @State private var sendCount = 0
    @FocusState private var inputFocused: Bool

    private let bottomID = "bottom"

    var body: some View {
        let messages = conversationID.flatMap { store.conversation($0) }?.messages ?? []
        let isStreaming = conversationID != nil && store.streamingID == conversationID

        Group {
            if messages.isEmpty {
                Greeting()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { inputFocused = false }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach(messages) { message in
                                MessageRow(
                                    message: message,
                                    isStreaming: isStreaming && message.id == messages.last?.id,
                                    isLast: message.id == messages.last?.id,
                                    onRetry: { if let id = conversationID { store.retry(in: id) } }
                                )
                                .id(message.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(bottomID)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: conversationID) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: messages.last?.content) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: messages.count) {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    }
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Composer(
                draft: $draft,
                isStreaming: isStreaming,
                isBusy: store.streamingID != nil,
                focused: $inputFocused,
                onSend: send,
                onStop: { store.stop() }
            )
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sendCount)
        .onAppear(perform: takePendingDraft)
        .onChange(of: store.pendingDraft) { takePendingDraft() }
    }

    /// Text from a qwen:// link (Share to Qwen) goes into the message box.
    private func takePendingDraft() {
        guard let text = store.pendingDraft else { return }
        store.pendingDraft = nil
        draft = text.isEmpty ? draft : text + "\n\n"
        inputFocused = true
    }

    private func send() {
        store.send(draft)
        draft = ""
        sendCount += 1
    }
}

/// Shown when no chat is open. Offers to start the server when it's stopped.
struct Greeting: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkle")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.tint)
            Text(Self.greeting)
                .font(.system(size: 32, weight: .regular, design: .serif))
                .multilineTextAlignment(.center)
            Text("Running on your Mac")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if store.status == .stopped || store.status == .starting {
                Button {
                    Task { await store.controlServer(.start) }
                } label: {
                    HStack(spacing: 8) {
                        if store.controlBusy || store.status == .starting {
                            ProgressView()
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(store.status == .starting ? "Starting server…" : "Start server")
                    }
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.controlBusy || store.status == .starting)
                .padding(.top, 8)
            }
        }
        .padding()
    }

    static var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 0..<5: "Up late?"
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }
}

struct MessageRow: View {
    let message: ChatMessage
    /// This is the reply being written right now.
    let isStreaming: Bool
    let isLast: Bool
    let onRetry: () -> Void

    @Environment(ChatStore.self) private var store
    @State private var copied = false

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 48)
                Text(message.content)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if message.content.isEmpty && isStreaming {
                    HStack(spacing: 10) {
                        ThinkingDots()
                        if let activity = store.activity {
                            Text(activity)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                } else if message.isError {
                    Label(message.content, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                } else {
                    MarkdownView(text: message.content)
                        .textSelection(.enabled)
                }

                if let note = message.searchNote {
                    Label(note, systemImage: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let sources = message.sources, !sources.isEmpty, !message.content.isEmpty {
                    SourcesList(sources: sources)
                }
                if !isStreaming {
                    actions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actions: some View {
        HStack(spacing: 18) {
            if !message.isError {
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = message.content
                    #endif
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel(copied ? "Copied" : "Copy reply")
                .sensoryFeedback(.success, trigger: copied) { _, new in new }
            }
            if isLast {
                Button(action: onRetry) {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Retry")
            }
            if let stats = message.stats {
                Text(stats.label)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
    }
}

/// Numbered links to the web results a reply used.
struct SourcesList: View {
    let sources: [SearchResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sources")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                if let url = URL(string: source.url) {
                    Link(destination: url) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(index + 1)")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .frame(minWidth: 16)
                                .padding(.vertical, 1)
                                .background(Theme.surface, in: Capsule())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(source.title)
                                    .font(.caption)
                                    .lineLimit(1)
                                Text(source.host)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
    }
}

/// Three dots that pulse while the model reads the prompt.
struct ThinkingDots: View {
    @State private var animating = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(.tint)
                    .frame(width: 8, height: 8)
                    .scaleEffect(animating ? 1 : 0.6)
                    .opacity(animating ? 1 : 0.3)
                    .animation(
                        .easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.2),
                        value: animating
                    )
            }
        }
        .onAppear { animating = true }
        .accessibilityLabel("Thinking")
    }
}

/// The rounded input box with the send / stop button inside it.
struct Composer: View {
    @AppStorage(WebSearch.enabledKey) private var searchEnabled = false
    @Binding var draft: String
    let isStreaming: Bool
    let isBusy: Bool
    var focused: FocusState<Bool>.Binding
    let onSend: () -> Void
    let onStop: () -> Void

    private var canSend: Bool {
        !isBusy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            Button {
                searchEnabled.toggle()
            } label: {
                Image(systemName: "globe")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(searchEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(searchEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear)))
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
            .padding(.bottom, 6)
            .accessibilityLabel(searchEnabled ? "Web search on" : "Web search off")
            .sensoryFeedback(.selection, trigger: searchEnabled)

            TextField(searchEnabled ? "Search the web…" : "Message Qwen", text: $draft, axis: .vertical)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .focused(focused)
                .padding(.leading, 6)
                .padding(.vertical, 13)

            Button {
                if isStreaming { onStop() } else { onSend() }
            } label: {
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(canSend || isStreaming ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.35)))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSend && !isStreaming)
            .padding(6)
            .accessibilityLabel(isStreaming ? "Stop" : "Send")
            .animation(.easeOut(duration: 0.15), value: canSend)
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Theme.border, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Theme.background.ignoresSafeArea(edges: .bottom))
    }
}
