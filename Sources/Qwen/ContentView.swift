import SwiftUI

/// The main screen: the current chat, with the chat list and a new-chat button in the top bar.
struct ContentView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ServerSettings.apiKeyKey) private var apiKey = ""
    @State private var showHistory = false
    @State private var showSettings = false

    var body: some View {
        ChatView(conversationID: store.currentID)
            .safeAreaInset(edge: .top, spacing: 0) { header }
        .sheet(isPresented: $showHistory) {
            HistoryView(showSettings: $showSettings)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .task {
            if apiKey.isEmpty { showSettings = true }
            while !Task.isCancelled {
                await store.refreshStatus()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onOpenURL { store.handle($0) }
        .onChange(of: scenePhase) {
            store.sceneChanged(active: scenePhase == .active)
        }
    }

    /// Studio header: chats on the left, the chat title and the Mac's state in the middle
    /// (tap for Settings), new chat on the right.
    private var header: some View {
        HStack(spacing: Theme.space3) {
            StudioIconButton(systemImage: "line.3.horizontal", label: "Chats") {
                showHistory = true
            }
            Button {
                showSettings = true
            } label: {
                VStack(spacing: Theme.space1) {
                    Text(title)
                        .font(Theme.title)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        StatusDot(status: store.status, size: 7)
                        Text(store.routeLabel)
                            .font(Theme.data)
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .animation(Theme.enter, value: store.routeLabel)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: Theme.controlSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .accessibilityLabel("\(title). \(store.status.label). Opens settings.")
            StudioIconButton(systemImage: "plus", label: "New chat", kind: .filled) {
                withAnimation(Theme.enter) { store.currentID = nil }
            }
            .disabled(store.currentID == nil)
            .opacity(store.currentID == nil ? 0.4 : 1)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space2)
        .background(Theme.background.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private var title: String {
        guard let id = store.currentID, let conversation = store.conversation(id) else { return "Qwen" }
        return conversation.title
    }
}

struct StatusDot: View {
    let status: ServerStatus
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .fill(status.color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
