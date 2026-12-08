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
    @AppStorage(Speaker.voiceKey) private var speechVoice = ""
    @AppStorage(Speaker.rateKey) private var speechRate = 1.0
    @State private var memoryFacts = Memory.facts
    @State private var newFact = ""
    @State private var checking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    labeled("Home") { plainField("http://192.168.1.172:8080", text: $serverURL) }
                    labeled("Away") { plainField("Tailscale address", text: $awayURL) }
                    labeled("Key") {
                        plainField("From ~/models/key.txt", text: $apiKey)
                            .font(.body.monospaced())
                    }
                } header: {
                    Text("Your Mac")
                } footer: {
                    Text("Home is used on your Wi-Fi; Away (Tailscale) when home doesn't answer.")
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
                        Text("Controls appear once the helper is installed on your Mac.")
                    } else {
                        Text("Starts by itself at login and updates itself every 6 hours.")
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
                    NavigationLink {
                        Form {
                            Section {
                                labeled("Tavily") {
                                    plainField("API key", text: $tavilyKey).font(.body.monospaced())
                                }
                                labeled("Firecrawl") {
                                    plainField("API key", text: $firecrawlKey).font(.body.monospaced())
                                }
                                labeled("You.com") {
                                    plainField("API key", text: $youKey).font(.body.monospaced())
                                }
                                if let signup = searchProvider.signupURL {
                                    Link("Get a free \(searchProvider.label) key", destination: signup)
                                }
                            } footer: {
                                Text("The first one picked is tried first; if it fails or runs out, the next one with a key is used. Tavily and Firecrawl: about 1,000 free searches a month each. You.com: about 100 a day.")
                            }
                            .listRowBackground(Theme.surface)
                        }
                        .scrollContentBackground(.hidden)
                        .background(Theme.background)
                        .navigationTitle("Search keys")
                    } label: {
                        HStack {
                            Text("Search keys")
                            Spacer()
                            Text("\(keyCount) of 3")
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                } header: {
                    Text("Web search")
                } footer: {
                    Text(searchAlways
                        ? "Every question checks the web first (not writing or small talk), so answers are current."
                        : "Searches only when a question looks like it needs current info. Faster.")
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
                    Text("Kept on this phone and used in answers. In chat: \"remember …\", \"forget …\", \"what do you remember?\". Swipe left to delete.")
                }
                .listRowBackground(Theme.surface)
                .onAppear { memoryFacts = Memory.facts }

                Section {
                    Picker("Voice", selection: $speechVoice) {
                        Text("Automatic (best available)").tag("")
                        ForEach(Speaker.englishVoices, id: \.identifier) { voice in
                            Text(Speaker.label(for: voice)).tag(voice.identifier)
                        }
                    }
                    HStack {
                        Image(systemName: "tortoise")
                            .foregroundStyle(Theme.textMuted)
                        Slider(value: $speechRate, in: 0.5...1.5, step: 0.05)
                        Image(systemName: "hare")
                            .foregroundStyle(Theme.textMuted)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Reading speed")
                    Button {
                        Speaker.shared.preview()
                    } label: {
                        Label("Preview", systemImage: "play.circle")
                    }
                } header: {
                    Text("Read aloud")
                } footer: {
                    Text("For better voices: iPhone Settings → Accessibility → Read & Speak → Voices → English, then download one marked Enhanced or Premium.")
                }
                .listRowBackground(Theme.surface)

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

    private var keyCount: Int {
        [tavilyKey, firecrawlKey, youKey].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    /// A field with a short label on the left, so the rows read at a glance.
    private func labeled(_ title: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(spacing: Theme.space3) {
            Text(title)
                .foregroundStyle(Theme.textMuted)
                .frame(width: 84, alignment: .leading)
            field()
        }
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
