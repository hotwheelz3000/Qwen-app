import SwiftUI

/// Server address and key, colors, and an optional system prompt.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ChatStore.self) private var store
    @AppStorage(ServerSettings.urlKey) private var serverURL = ServerSettings.defaultURL
    @AppStorage(ServerSettings.awayURLKey) private var awayURL = ""
    @AppStorage(ServerSettings.apiKeyKey) private var apiKey = ""
    @AppStorage(ServerSettings.systemPromptKey) private var systemPrompt = ""
    @AppStorage(Theme.accentKey) private var accentHex = Theme.defaultAccent
    @AppStorage(Theme.appearanceKey) private var appearance = Appearance.dark
    @AppStorage(WebSearch.autoKey) private var searchAuto = true
    @AppStorage(WebSearch.alwaysKey) private var searchAlways = true
    @AppStorage(WebSearch.providerKey) private var searchProvider = SearchProvider.tavily
    @AppStorage(WebSearch.tavilyKeyKey) private var tavilyKey = ""
    @AppStorage(WebSearch.firecrawlKeyKey) private var firecrawlKey = ""
    @AppStorage(WebSearch.youKeyKey) private var youKey = ""
    @AppStorage(Memory.cityKey) private var memoryCity = ""
    @State private var memoryFacts = Memory.facts
    @State private var newFact = ""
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
                .listRowBackground(Theme.surface)

                Section {
                    plainField("http://100.x.y.z:8080", text: $awayURL)
                } header: {
                    Text("Away from home (Tailscale)")
                } footer: {
                    Text("With Tailscale on the Mac and this phone, put the Mac's Tailscale address here. The app uses it when the home address doesn't answer.")
                }
                .listRowBackground(Theme.surface)

                Section {
                    HStack {
                        StatusDot(status: store.status)
                        Text(store.status.label)
                        Spacer()
                        if checking || store.controlBusy {
                            ProgressView()
                        } else {
                            Button("Check") { check() }
                        }
                    }
                    if store.control != nil {
                        HStack(spacing: Theme.space2) {
                            controlButton("Start", systemImage: "play.fill", action: .start)
                                .disabled(store.control?.running == true)
                            controlButton("Stop", systemImage: "stop.fill", action: .stop)
                                .disabled(store.control?.running != true)
                            controlButton("Restart", systemImage: "arrow.clockwise", action: .restart)
                        }
                        .disabled(store.controlBusy)
                    }
                    if store.control != nil {
                        Button {
                            Task { await store.updateMac() }
                        } label: {
                            HStack {
                                Label(store.updating ? "Updating your Mac…" : "Update Mac now",
                                      systemImage: "arrow.down.circle")
                                Spacer()
                                if store.updating { ProgressView() }
                            }
                        }
                        .disabled(store.updating)
                        if let message = store.updateMessage {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                    if let error = store.controlError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Server")
                } footer: {
                    if store.control == nil {
                        Text("Start / Stop buttons appear once the helper is installed on your Mac (port 8081).")
                    } else {
                        Text("Helper connected. The server also starts by itself when the Mac logs in.")
                    }
                }
                .listRowBackground(Theme.surface)

                Section {
                    Toggle("Search the web automatically", isOn: $searchAuto)
                    if searchAuto {
                        Toggle("Always search (most current answers)", isOn: $searchAlways)
                    }
                    Picker("Search with", selection: $searchProvider) {
                        ForEach(SearchProvider.allCases) { provider in
                            Text(provider.label).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)
                    plainField("Tavily API key", text: $tavilyKey)
                        .font(.body.monospaced())
                    plainField("Firecrawl API key (backup)", text: $firecrawlKey)
                        .font(.body.monospaced())
                    plainField("You.com API key (optional backup)", text: $youKey)
                        .font(.body.monospaced())
                    if let signup = searchProvider.signupURL {
                        Link("Get a free \(searchProvider.label) key", destination: signup)
                    }
                } header: {
                    Text("Web search")
                } footer: {
                    Text("With Always search on, every question checks the web first (except writing and small talk), so answers are current; turn it off for faster replies that search only when a question looks like it needs it. If one provider fails or runs out, the next one with a key is used. Tavily and Firecrawl: about 1,000 free searches a month each. You.com: 100 a day.")
                }
                .listRowBackground(Theme.surface)

                Section {
                    TextField("Your city (for the weather)", text: $memoryCity)
                        .textContentType(.addressCity)
                    ForEach(memoryFacts, id: \.self) { fact in
                        Text(fact)
                    }
                    .onDelete { offsets in
                        memoryFacts.remove(atOffsets: offsets)
                        Memory.facts = memoryFacts
                    }
                    HStack {
                        TextField("Add something to remember", text: $newFact)
                            .onSubmit(addFact)
                        if !newFact.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Add", action: addFact)
                        }
                    }
                } header: {
                    Text("Memory")
                } footer: {
                    Text("Qwen keeps these on this phone and uses them in its answers. In chat you can also say \"remember …\", \"forget …\" or \"what do you remember?\". Swipe left to delete one.")
                }
                .listRowBackground(Theme.surface)
                .onAppear { memoryFacts = Memory.facts }

                Section("Appearance") {
                    Picker("Mode", selection: $appearance) {
                        ForEach(Appearance.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Accent color")
                        HStack(spacing: 0) {
                            ForEach(Theme.presets) { preset in
                                swatch(preset)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    ColorPicker("Custom color", selection: customColor, supportsOpacity: false)
                }
                .listRowBackground(Theme.surface)

                Section {
                    TextField("Optional instructions for every chat", text: $systemPrompt, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("System prompt")
                }
                .listRowBackground(Theme.surface)

                Section {
                    Text(BuildInfo.label)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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
        .tint(Color(hex: accentHex))
        .preferredColorScheme(appearance.scheme)
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { Color(hex: accentHex) },
            set: { accentHex = $0.hexString }
        )
    }

    private func swatch(_ preset: AccentPreset) -> some View {
        let selected = preset.hex.caseInsensitiveCompare(accentHex) == .orderedSame
        return Button {
            accentHex = preset.hex
        } label: {
            Circle()
                .fill(Color(hex: preset.hex))
                .frame(width: 32, height: 32)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.onAccent(preset.hex))
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .overlay(Circle().stroke(Theme.text.opacity(selected ? 0.6 : 0), lineWidth: 2).padding(-4))
                .frame(width: Theme.controlSize, height: Theme.controlSize)
                .contentShape(Circle())
                .animation(Theme.press, value: selected)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(preset.name + (selected ? ", selected" : ""))
    }

    private func controlButton(_ title: String, systemImage: String, action: ControlAction) -> some View {
        Button {
            Task { await store.controlServer(action) }
        } label: {
            ControlTile(title: title, systemImage: systemImage)
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .accessibilityLabel(title + " server")
    }

    private func addFact() {
        let fact = newFact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty else { return }
        if let place = Memory.place(in: fact) {
            memoryCity = place
        } else if !memoryFacts.contains(fact) {
            memoryFacts.append(fact)
            Memory.facts = memoryFacts
        }
        newFact = ""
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

/// One Start / Stop / Restart tile: icon over a one-line label, so it never wraps at large text sizes.
private struct ControlTile: View {
    let title: String
    let systemImage: String

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: Theme.space1) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(Theme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(isEnabled ? Theme.text : Theme.textFaint)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .fill(isEnabled ? Theme.raised : Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .opacity(isEnabled ? 1 : 0.6)
        .animation(Theme.enter, value: isEnabled)
    }
}
