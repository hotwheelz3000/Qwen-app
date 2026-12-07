import SwiftUI

/// Server address, key and optional system prompt.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ChatStore.self) private var store
    @AppStorage(ServerSettings.urlKey) private var serverURL = ServerSettings.defaultURL
    @AppStorage(ServerSettings.apiKeyKey) private var apiKey = ""
    @AppStorage(ServerSettings.systemPromptKey) private var systemPrompt = ""
    @State private var checking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    plainField("http://192.168.1.172:8080", text: $serverURL)
                    plainField("Key", text: $apiKey)
                        .font(.body.monospaced())
                } header: {
                    Text("Your Mac")
                } footer: {
                    Text("The server's address on your home Wi-Fi, and the key in ~/models/key.txt on the Mac.")
                }

                Section("Connection") {
                    HStack {
                        StatusDot(status: store.status)
                        Text(store.status.label)
                        Spacer()
                        if checking {
                            ProgressView()
                        } else {
                            Button("Check") { check() }
                        }
                    }
                }

                Section {
                    TextField("Optional instructions for every chat", text: $systemPrompt, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("System prompt")
                }

                Section {
                    Text(BuildInfo.label)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onDisappear {
                Task { await store.refreshStatus() }
            }
        }
    }

    private func plainField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .autocorrectionDisabled()
        #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
        #endif
    }

    private func check() {
        checking = true
        Task {
            await store.refreshStatus()
            checking = false
        }
    }
}
