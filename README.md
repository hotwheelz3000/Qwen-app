# Qwen

An iPhone chat app for the local model running on my iMac with [llama-mc](https://github.com/buyddy/llama-mc) (`llama-server`). Built with [xtool](https://xtool.sh) from my iOS app template; GitHub Actions builds an unsigned `.ipa` and publishes `main`'s builds as the `latest` release.

## What it does

- Opens on a greeting with the message box ready; the chat starts on the first send. The pencil button starts a new chat, the menu button lists past chats (tap to open, swipe to delete).
- Chats with the server's OpenAI-style API (`/v1/chat/completions`) and streams replies as they're written. The send button turns into Stop while a reply comes in.
- Replies show formatted: headings, lists, quotes and code blocks (with a Copy button). Under each reply: copy, and retry on the last one.
- Saves chats on the phone (Documents/conversations.json).
- Server status under the title: green connected, yellow model loading, orange wrong key, red can't reach the Mac. It checks `/v1/models` every 15 seconds. Tap the title for Settings.
- Settings: the server address (default `http://192.168.1.172:8080`), the key (from `~/models/key.txt` on the Mac), Appearance (Auto / Light / Dark, six accent colors or a custom one), and an optional system prompt sent with every chat.

## Setup on the Mac

Start the server so the phone can reach it (same Wi-Fi):

```bash
IMC_DEVICE=MTL0 ~/.local/bin/llama-server-mc -m ~/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf -c 16384 -np 1 --host 0.0.0.0 --port 8080 --api-key $(cat ~/models/key.txt)
```

The app uses plain `http` on the home network, allowed by `NSAllowsLocalNetworking` in `Qwen-Info.plist`. iOS asks for Local Network permission the first time; allow it.

## Files

- `Sources/Qwen/`: `QwenApp.swift` (entry, colors), `ContentView.swift` (top bar), `ChatView.swift` (messages, greeting, composer), `MarkdownView.swift` (reply formatting), `HistoryView.swift` (chat list), `SettingsView.swift`, `Theme.swift` (palette, accent colors), `ChatStore.swift` (chats, streaming, saving), `LlamaClient.swift` (API calls), `ServerSettings.swift`, `Models.swift`.
- `Qwen-Info.plist`: shown name, version, network settings.
- `Resources/AppIcon.png`: the app icon (1024x1024), set as `iconPath` in `xtool.yml`.
- `.github/workflows/build-ipa.yml`: builds the IPA on every push; `main` publishes the `latest` release.
