import SwiftUI

/// The main screen: the current chat, with the chat list and a new-chat button in the top bar.
struct ContentView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ServerSettings.apiKeyKey) private var apiKey = ""
    @State private var showHistory = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ChatView(conversationID: store.currentID)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            showHistory = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                        }
                        .accessibilityLabel("Chats")
                    }
                    ToolbarItem(placement: .principal) {
                        Button {
                            showSettings = true
                        } label: {
                            VStack(spacing: 1) {
                                Text(title)
                                    .font(.headline)
                                    .fontDesign(.serif)
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    StatusDot(status: store.status, size: 6)
                                    Text(statusLine)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(title). Server: \(store.status.label). Opens settings.")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            store.currentID = nil
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .disabled(store.currentID == nil)
                        .accessibilityLabel("New chat")
                    }
                }
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Theme.background, for: .navigationBar)
            #endif
        }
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
            if scenePhase == .active {
                Task { await store.refreshStatus() }
            }
        }
    }

    private var statusLine: String {
        store.usingAway && store.status == .online ? "Connected · Tailscale" : store.status.label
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
