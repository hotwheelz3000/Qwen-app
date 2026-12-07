# Qwen

An iPhone chat app for the local model running on my iMac with [llama-mc](https://github.com/buyddy/llama-mc) (`llama-server`). Built with [xtool](https://xtool.sh) from my iOS app template; GitHub Actions builds an unsigned `.ipa` and publishes `main`'s builds as the `latest` release.

## What it does

- Chats with the server's OpenAI-style API (`/v1/chat/completions`) and streams replies as they're written. A Stop button cancels a reply.
- Saves chats on the phone (Documents/conversations.json). Swipe a chat in the list to delete it.
- Status dot in the top bar: green connected, yellow model loading, orange wrong key, red can't reach the Mac. It checks `/v1/models` every 15 seconds.
- Settings: the server address (default `http://192.168.1.172:8080`), the key (from `~/models/key.txt` on the Mac), and an optional system prompt sent with every chat.

## Setup on the Mac

Start the server so the phone can reach it (same Wi-Fi):

```bash
IMC_DEVICE=MTL0 ~/.local/bin/llama-server-mc -m ~/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf -c 16384 -np 1 --host 0.0.0.0 --port 8080 --api-key $(cat ~/models/key.txt)
```

The app uses plain `http` on the home network, allowed by `NSAllowsLocalNetworking` in `Qwen-Info.plist`. iOS asks for Local Network permission the first time; allow it.

## Files

- `Sources/Qwen/`: `QwenApp.swift` (entry), `ContentView.swift` (chat list), `ChatView.swift` (messages and input), `SettingsView.swift`, `ChatStore.swift` (chats, streaming, saving), `LlamaClient.swift` (API calls), `ServerSettings.swift`, `Models.swift`.
- `Qwen-Info.plist`: shown name, version, network settings.
- `.github/workflows/build-ipa.yml`: builds the IPA on every push; `main` publishes the `latest` release.
