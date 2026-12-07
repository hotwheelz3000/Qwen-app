import SwiftUI

/// The chat list, with the server status and Settings in the top bar.
struct ContentView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ServerSettings.apiKeyKey) private var apiKey = ""
    @State private var path: [UUID] = []
    @State private var showSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.conversations.isEmpty {
                    ContentUnavailableView {
                        Label("No chats yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Chat with the model running on your Mac.")
                    } actions: {
                        Button("New Chat") { newChat() }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    chatList
                }
            }
            .navigationTitle("Qwen")
            .navigationDestination(for: UUID.self) { id in
                ChatView(conversationID: id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        showSettings = true
                    } label: {
                        HStack(spacing: 6) {
                            StatusDot(status: store.status)
                            Image(systemName: "gearshape")
                        }
                    }
                    .accessibilityLabel("Settings. Server: \(store.status.label)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New chat")
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
        .task {
            if apiKey.isEmpty { showSettings = true }
            while !Task.isCancelled {
                await store.refreshStatus()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                Task { await store.refreshStatus() }
            }
        }
    }

    private var chatList: some View {
        List {
            ForEach(store.sorted) { conversation in
                NavigationLink(value: conversation.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(conversation.title)
                            .lineLimit(1)
                        Text(conversation.messages.last?.content ?? "")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { store.sorted[$0].id }
                for id in ids {
                    store.delete(id)
                }
            }
        }
    }

    private func newChat() {
        path = [store.newConversation()]
    }
}

struct StatusDot: View {
    let status: ServerStatus

    var body: some View {
        Circle()
            .fill(status.color)
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}
