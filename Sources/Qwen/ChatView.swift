import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// One chat (or the greeting when none is open) with the composer at the bottom.
struct ChatView: View {
    let conversationID: UUID?

    @Environment(ChatStore.self) private var store
    @State private var draft = ""
    @State private var detailed = false
    @State private var research = false
    /// Changed after each send: a fresh text field can't hold on to the sent words, which the
    /// keyboard's autocorrect or dictation sometimes puts back after the box is cleared.
    @State private var fieldID = UUID()
    @State private var dictation = Dictation()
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
                    .transition(.opacity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Theme.space6) {
                            ForEach(messages) { message in
                                MessageRow(
                                    message: message,
                                    isStreaming: isStreaming && message.id == messages.last?.id,
                                    isLast: message.id == messages.last?.id,
                                    onRetry: { if let id = conversationID { store.retry(in: id) } },
                                    onFlag: {
                                        if let id = conversationID { Task { await store.flag(message.id, in: id) } }
                                    }
                                )
                                .id(message.id)
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 8)),
                                    removal: .opacity
                                ))
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(bottomID)
                        }
                        .padding(.horizontal, Theme.space4)
                        .padding(.vertical, Theme.space5)
                        .animation(Theme.enter, value: messages.count)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: conversationID) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: messages.last?.content) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    .onChange(of: messages.count) {
                        withAnimation(Theme.enter) { proxy.scrollTo(bottomID, anchor: .bottom) }
                    }
                }
            }
        }
        .animation(Theme.enter, value: messages.isEmpty)
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, Theme.space4)
                    .padding(.vertical, Theme.space2)
                    .background(Theme.raised, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    .padding(.bottom, Theme.space3)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(Theme.enter, value: store.toast)
        .safeAreaInset(edge: .bottom) {
            Composer(
                draft: $draft,
                dictation: dictation,
                detailed: $detailed,
                research: $research,
                fieldID: fieldID,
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
        if dictation.isRecording { dictation.stop() }
        let sent = draft
        let keepKeyboard = inputFocused
        store.send(draft, detailed: detailed, research: research)
        draft = ""
        detailed = false
        research = false
        fieldID = UUID()
        // The fresh field starts unfocused: give it the keyboard back if it had it.
        if keepKeyboard {
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                inputFocused = true
            }
        }
        // The keyboard's own dictation can put its final words back a moment after Send.
        // If the box refills with what was just sent, clear it again.
        Task {
            for delay in [0.3, 0.8, 1.5] {
                try? await Task.sleep(for: .seconds(delay))
                let now = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                let was = sent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !now.isEmpty, was.hasPrefix(now) || now.hasPrefix(was) {
                    draft = ""
                    fieldID = UUID()
                }
            }
        }
        sendCount += 1
    }
}

/// Shown when no chat is open. Offers to start the server when it's stopped.
struct Greeting: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.accentHex) private var accentHex

    var body: some View {
        VStack(spacing: Theme.space4) {
            Text(Self.greeting)
                .font(Theme.display)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)

            if store.status == .stopped || store.status == .starting {
                Button {
                    Task { await store.controlServer(.start) }
                } label: {
                    HStack(spacing: Theme.space2) {
                        if store.controlBusy || store.status == .starting {
                            ProgressView().tint(Color.onAccent(accentHex))
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(store.status == .starting ? "Starting server…" : "Start server")
                    }
                    .font(Theme.label)
                    .foregroundStyle(Color.onAccent(accentHex))
                    .padding(.horizontal, Theme.space4)
                    .frame(height: Theme.controlSize)
                    .background(.tint, in: RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous))
                }
                .buttonStyle(PressStyle(scale: 0.96))
                .disabled(store.controlBusy || store.status == .starting)
                .padding(.top, Theme.space2)
            }
        }
        .padding(.horizontal, Theme.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    let onFlag: () -> Void

    @Environment(ChatStore.self) private var store
    @State private var copied = false
    @State private var showSources = false

    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: Theme.space2) {
                if !message.content.isEmpty {
                    HStack {
                        Spacer(minLength: 48)
                        Text(message.content)
                            .font(Theme.body)
                            .lineSpacing(3)
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                            .padding(.horizontal, Theme.space4)
                            .padding(.vertical, Theme.space3)
                            .background(Theme.raised, in: userShape)
                            .overlay(userShape.stroke(Theme.border, lineWidth: 1))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: Theme.space3) {
                HStack(spacing: Theme.space2) {
                    let source = message.calculated == true ? "CALC" : (message.model ?? store.modelLabel)
                    Readout(text: source, highlighted: true, systemImage: Readout.icon(for: source))
                }

                if message.content.isEmpty && isStreaming {
                    HStack(spacing: Theme.space3) {
                        ThinkingDots()
                        if let activity = store.activity {
                            Text(activity)
                                .font(Theme.label)
                                .foregroundStyle(Theme.textMuted)
                                .contentTransition(.opacity)
                        }
                    }
                    .padding(.vertical, Theme.space1)
                    .animation(Theme.enter, value: store.activity)
                } else if message.isError {
                    Label(message.content, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Theme.danger)
                } else {
                    MarkdownView(text: message.content)
                        .textSelection(.enabled)
                }

                if message.interrupted == true && !isStreaming {
                    Label("Cut off when you left the app. It picks up again when you're back.", systemImage: "pause.circle")
                        .font(.caption)
                        .foregroundStyle(Theme.textMuted)
                }
                if let note = message.searchNote {
                    Label(note, systemImage: "globe")
                        .font(.caption)
                        .foregroundStyle(Theme.textMuted)
                }
                if !isStreaming {
                    VStack(alignment: .leading, spacing: 0) {
                        actions
                        if let stats = message.stats {
                            Text(stats.label.uppercased())
                                .font(Theme.data)
                                .monospacedDigit()
                                .foregroundStyle(Theme.textFaint)
                                .lineLimit(1)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var userShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: Theme.radiusBubble, bottomLeadingRadius: Theme.radiusBubble,
            bottomTrailingRadius: 4, topTrailingRadius: Theme.radiusBubble, style: .continuous
        )
    }

    private var actions: some View {
        HStack(spacing: Theme.space1) {
            if let sources = message.sources, !sources.isEmpty, !message.content.isEmpty {
                Button {
                    showSources = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                        Text(sources.count == 1 ? "1 source" : "\(sources.count) sources")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.horizontal, Theme.space3)
                    .frame(height: 30)
                    .background(Theme.raised, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    .fixedSize()
                    .frame(minHeight: Theme.controlSize)
                    .contentShape(Rectangle())
                }
                .padding(.leading, Theme.space3)
                .padding(.trailing, Theme.space1)
                .sheet(isPresented: $showSources) {
                    SourcesSheet(sources: sources)
                }
            }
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
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: Theme.controlSize, height: Theme.controlSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(copied ? "Copied" : "Copy reply")
                .sensoryFeedback(.success, trigger: copied) { _, new in new }

                let speaking = Speaker.shared.speakingID == message.id
                Button {
                    Speaker.shared.toggle(message)
                } label: {
                    Image(systemName: speaking ? "stop.circle" : "speaker.wave.2")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: Theme.controlSize, height: Theme.controlSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(speaking ? "Stop reading" : "Read aloud")

                Button(action: onFlag) {
                    Image(systemName: message.flagged == true ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: Theme.controlSize, height: Theme.controlSize)
                        .contentShape(Rectangle())
                }
                .disabled(message.flagged == true)
                .sensoryFeedback(.impact, trigger: message.flagged == true)
                .accessibilityLabel(message.flagged == true ? "Reported" : "Bad answer")
            }
            if isLast {
                Button(action: onRetry) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: Theme.controlSize, height: Theme.controlSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Retry")
            }
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(Theme.textFaint)
        .buttonStyle(PressStyle())
        .padding(.leading, -Theme.space3)
    }
}

/// The web results behind a reply, opened from its sources pill.
struct SourcesSheet: View {
    let sources: [SearchResult]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                SourcesList(sources: sources)
                    .padding(Theme.space4)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sources")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Numbered links to the web results a reply used.
struct SourcesList: View {
    let sources: [SearchResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                if let url = URL(string: source.url) {
                    Link(destination: url) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.space3) {
                            Text(String(format: "%02d", index + 1))
                                .font(Theme.data)
                                .foregroundStyle(Theme.textFaint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(source.host)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textFaint)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textFaint)
                        }
                        .padding(.horizontal, Theme.space3)
                        .frame(minHeight: Theme.controlSize + 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                    if index < sources.count - 1 {
                        Divider().overlay(Theme.border)
                    }
                }
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sources")
    }
}

/// Three level-meter bars that rise and fall while Qwen works. Reduce Motion shows them still.
struct ThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Driven by the clock, not a repeating animation: those stop whenever the list redraws
    // (every streamed word or status change), which left the bars frozen.
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (sin(time * 7 - Double(index) * 0.9) + 1) / 2
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(.tint)
                        .frame(width: 4, height: reduceMotion ? 9 : 5 + 9 * phase)
                }
            }
            .frame(height: 14, alignment: .bottom)
        }
        .accessibilityLabel("Working")
    }
}

/// The message field with the send / stop button inside it.
struct Composer: View {
    @Binding var draft: String
    let dictation: Dictation
    /// On: the next question gets a full answer instead of a short one. Turns off after sending.
    @Binding var detailed: Bool
    /// On: the next question is researched (several searches, whole articles, ~1-2 min).
    @Binding var research: Bool
    let fieldID: UUID
    let isStreaming: Bool
    let isBusy: Bool
    var focused: FocusState<Bool>.Binding
    let onSend: () -> Void
    let onStop: () -> Void

    @Environment(\.accentHex) private var accentHex
    /// What was typed before dictation started; the spoken words go after it.
    @State private var typedBeforeDictation = ""

    private var canSend: Bool {
        !isBusy && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            if detailed || research {
                Button {
                    detailed = false
                    research = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: research ? "sparkle.magnifyingglass" : "text.justify.leading")
                        Text(research ? "Deep research · 1-2 min" : "Detailed answer")
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tint)
                    .padding(.horizontal, Theme.space3)
                    .frame(height: 26)
                    .overlay(Capsule().stroke(.tint, lineWidth: 1))
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, Theme.space4)
                .padding(.top, Theme.space2)
                .accessibilityLabel(research ? "Deep research on. Tap to turn off." : "Detailed answer on. Tap to turn off.")
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if let error = dictation.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, Theme.space4)
                    .padding(.top, Theme.space2)
            }
        HStack(alignment: .bottom, spacing: Theme.space1) {
            Button {
                // Off → Detailed → Deep research → off.
                if research {
                    research = false
                } else if detailed {
                    detailed = false
                    research = true
                } else {
                    detailed = true
                }
            } label: {
                Image(systemName: research ? "sparkle.magnifyingglass" : detailed ? "text.justify.leading" : "text.alignleft")
                    .font(.system(size: 17, weight: detailed || research ? .bold : .medium))
                    .foregroundStyle(detailed || research ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.textMuted))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .padding(.leading, Theme.space1)
            .padding(.bottom, Theme.space1)
            .sensoryFeedback(.selection, trigger: detailed || research)
            .accessibilityLabel(research ? "Deep research on" : detailed ? "Detailed answer on" : "Answer length: normal")

            TextField(
                dictation.isRecording ? "Listening…" : research ? "What should I research?"
                    : detailed ? "Ask for a detailed answer" : "Ask Qwen",
                text: $draft, axis: .vertical
            )
                .id(fieldID)
                .font(Theme.body)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.text)
                .focused(focused)
                .padding(.leading, Theme.space1)
                .padding(.vertical, 12)

            Button {
                typedBeforeDictation = draft.isEmpty || dictation.isRecording ? draft : draft + " "
                Task {
                    await dictation.toggle { words in
                        draft = typedBeforeDictation + words
                    }
                }
            } label: {
                Image(systemName: dictation.isRecording ? "waveform" : "mic")
                    .font(.system(size: 17, weight: .medium))
                    .symbolEffect(.variableColor.iterative, isActive: dictation.isRecording)
                    .foregroundStyle(dictation.isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.textMuted))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .padding(.bottom, Theme.space1)
            .accessibilityLabel(dictation.isRecording ? "Stop dictation" : "Dictate")

            Button {
                if isStreaming { onStop() } else { onSend() }
            } label: {
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(canSend || isStreaming ? Color.onAccent(accentHex) : Theme.textFaint)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                            .fill(canSend || isStreaming ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.raised))
                    )
            }
            .buttonStyle(PressStyle())
            .disabled(!canSend && !isStreaming)
            .padding(Theme.space1)
            .accessibilityLabel(isStreaming ? "Stop" : "Send")
            .animation(Theme.press, value: canSend)
        }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusField, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusField, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, Theme.space3)
        .padding(.top, Theme.space2)
        // With the keyboard up, a clear gap above it like Messages: the keyboard's rounded top
        // edge otherwise covers the bottom of the box.
        .padding(.bottom, focused.wrappedValue ? 18 : Theme.space2)
        .animation(Theme.enter, value: focused.wrappedValue)
        .background(Theme.background.ignoresSafeArea(edges: .bottom))
    }
}
