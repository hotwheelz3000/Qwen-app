# Qwen

An iPhone chat app for the local model running on my iMac with [llama-mc](https://github.com/buyddy/llama-mc) (`llama-server`). Built with [xtool](https://xtool.sh) from my iOS app template; GitHub Actions builds an unsigned `.ipa` and publishes `main`'s builds as the `latest` release.

## What it does

- Opens on a greeting with the message box ready; the chat starts on the first send. The pencil button starts a new chat, the menu button lists past chats (tap to open, swipe to delete).
- Chats with the server's OpenAI-style API (`/v1/chat/completions`) and streams replies as they're written. The send button turns into Stop while a reply comes in.
- Replies show formatted: headings, lists, quotes and code blocks (with a Copy button). Under each reply: copy, and retry on the last one.
- Web search: the globe in the message box searches the web first (Tavily or You.com, picked in Settings with your own free key) and gives Qwen the top 5 results; the reply cites them as [1], [2] and lists the sources under it. Today's date is always sent, so the model doesn't assume its training year.
- Saves chats on the phone (Documents/conversations.json). The chat list has search (titles and messages); long-press a chat to rename or delete it.
- Under each reply: speed (tokens per second, tokens, total time), from the server's timings.
- Away from home: set the Mac's Tailscale address in Settings. The app tries the home address first and switches to Tailscale when it doesn't answer ("Connected · Tailscale").
- `qwen://new?text=...` opens a new chat with that text in the message box (for the Share to Qwen shortcut).
- Server status under the title: green connected, yellow loading or starting, gray stopped, orange wrong key, red can't reach the Mac. It checks `/v1/models` every 15 seconds. Tap the title for Settings.
- Settings: the server address (default `http://192.168.1.172:8080`), the key (from `~/models/key.txt` on the Mac), Appearance (Auto / Light / Dark, six accent colors or a custom one), and an optional system prompt sent with every chat.

## Setup on the Mac

Install the server and the control helper as LaunchAgents (once). Stop any server you started by hand in Terminal first:

```bash
curl -fsSL https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/install.sh | sh
```

- `com.hotwheelz3000.qwen-server` runs `~/.qwen-app/start-server.sh` (llama-server-mc with the Qwen3 4B model on port 8080). It starts at login; edit the model or flags in that script.
- `com.hotwheelz3000.qwen-control` runs `~/.qwen-app/control.js` with Node on port 8081. The app uses it for Start / Stop / Restart (Settings, and a Start button on the home screen when the server is stopped). It needs the same key as the server and can only run those three launchctl commands.
- Logs: `~/Library/Logs/qwen-server.log`, `~/Library/Logs/qwen-control.log`.
- Remove both: `curl -fsSL https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/uninstall.sh | sh`

The app uses plain `http` on the home network, allowed by `NSAllowsLocalNetworking` in `Qwen-Info.plist`. iOS asks for Local Network permission the first time; allow it.

## Files

- `Sources/Qwen/`: `QwenApp.swift` (entry, colors), `ContentView.swift` (top bar), `ChatView.swift` (messages, greeting, composer), `MarkdownView.swift` (reply formatting), `HistoryView.swift` (chat list), `SettingsView.swift`, `Theme.swift` (palette, accent colors), `ChatStore.swift` (chats, streaming, saving), `LlamaClient.swift` (API calls), `ServerSettings.swift`, `WebSearch.swift` (Tavily / You.com), `Models.swift`.
- `mac/`: `install.sh`, `uninstall.sh`, `start-server.sh`, `control.js` (the Mac side).
- `Qwen-Info.plist`: shown name, version, network settings.
- `Resources/AppIcon.png`: the app icon (1024x1024), set as `iconPath` in `xtool.yml`.
- `.github/workflows/build-ipa.yml`: builds the IPA on every push; `main` publishes the `latest` release.
