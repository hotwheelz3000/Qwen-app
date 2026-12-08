# Qwen

An iPhone chat app for the local model running on my iMac with [llama-mc](https://github.com/buyddy/llama-mc) (`llama-server`). Built with [xtool](https://xtool.sh) from my iOS app template; GitHub Actions builds an unsigned `.ipa` and publishes `main`'s builds as the `latest` release.

## What it does

- Opens on a greeting with the message box ready; the chat starts on the first send. The pencil button starts a new chat, the menu button lists past chats (tap to open, swipe to delete).
- Chats with the server's OpenAI-style API (`/v1/chat/completions`) and streams replies as they're written. The send button turns into Stop while a reply comes in.
- Replies show formatted: headings, lists, quotes and code blocks (with a Copy button). Under each reply: copy, and retry on the last one.
- Web search on every question except writing jobs and small talk, so answers are never from out-of-date memory. Older rule, kept in code: search for anything about how things are now or anything specific (people, products, places, recipes), skip only timeless facts, math, writing and small talk; when unclear, a quick yes/no from the model, and when in doubt, search. Naming a website searches only that site, with or without ".com" ("on Reddit", "reviews on Yelp"); reviews, recommendations and "worth it" questions also read Reddit threads; recipes and steps fetch the full page. Short follow-ups ("from the web", "what about X") search together with the previous question. Providers: Tavily first, then Firecrawl, then You.com, whichever has a key. A sources pill under the reply lists the results. Off switch in Settings. Today's date is always sent, so the model doesn't assume its training year.
- Scores come straight from ESPN's scoreboard feed (NBA, WNBA, NFL, MLB, NHL, college football and basketball): every game, exact, in about a second, no Mac needed. If the feed fails, web search answers instead.
- Settings file on GitHub (`config/app.json`): extra search words, prompt lines and limits, read at launch, so small tweaks need no new build.
- Brain on the Mac (`mac/brain.js`, port 8083): once the Mac installer has run, search, model choice and prompts happen on the Mac, and `mac/update.sh` pulls fixes from GitHub at login and every 6 hours, so most changes need no new build. Until then (or whenever the brain doesn't answer) the app does it all itself.
- More instant free sources: currency (Frankfurter / ECB rates), dictionary (Free Dictionary API), US holidays (Nager.Date plus common observances), TV episodes and tonight's schedule (TVmaze), latest releases and "who sings" (iTunes Search), short Wikipedia summaries for "who is / what is".
- ESPN also covers soccer (Premier League, MLS, Champions League, La Liga, Serie A, Bundesliga, Ligue 1, Liga MX), Formula 1 and UFC.
- Weather straight from Open-Meteo, with sunrise, sunset, UV and air quality (free, no key): today, tomorrow, a weekday, the weekend or the week, for the city you name or the one in Memory. About a second, no Mac needed.
- Memory: "remember …", "forget …", "what do you remember?" in chat, or the Memory section in Settings. Kept on the phone and sent with each question; your city is used for the weather.
- Update Mac now (Settings → Server): runs the Mac's updater right away through the helper and shows what changed.
- The status line shows BRAIN when the Mac brain is answering.
- Conversions and time zones answered instantly on the phone: "5 miles in km", "350F to C", "2 cups in ml", "what time is it in Tokyo", "3pm LA in London".
- Detailed switch (left of the message box): the next question gets a full answer from the 9B instead of a short one.
- Chats are named by the fast model after the first reply.
- The Mac brain keeps the Mac from sleeping while it's plugged in (the screen can still turn off).
- Mic button for dictation; speaker button under a reply reads it aloud.
- Leaving the app: it asks iOS for extra time to finish the reply. If the reply is cut off anyway, it's marked and asked again when you come back (reusing the same search results), and a finished reply in the background shows a "Qwen replied" notification.
- Two models, picked per reply: short, simple messages and answers read off the web (scores, dates, recipes, steps) go to the fast 4B; longer asks, explanations, writing, code and long chats go to the smart 9B (also used whenever the 4B isn't running). Retry always uses the 9B. Each reply's readout names its model.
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

- `com.hotwheelz3000.qwen-server` runs `~/.qwen-app/start-server.sh`: the smart model, Qwen3.5 9B (thinking off), on port 8080.
- `com.hotwheelz3000.qwen-fast` runs `~/.qwen-app/start-fast.sh`: the fast model, Qwen3 4B, fully on the GPU, on port 8082.
- Both start at login (the 9B 15 seconds after the 4B, so the 4B gets the GPU). Edit models or flags in those scripts.
- `com.hotwheelz3000.qwen-control` runs `~/.qwen-app/control.js` with Node on port 8081. The app uses it for Start / Stop / Restart (both models) (Settings, and a Start button on the home screen when the server is stopped). It needs the same key as the server and can only run those three launchctl commands.
- Logs: `~/Library/Logs/qwen-server.log`, `~/Library/Logs/qwen-control.log`.
- Remove both: `curl -fsSL https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/uninstall.sh | sh`

The app uses plain `http` on the home network, allowed by `NSAllowsLocalNetworking` in `Qwen-Info.plist`. iOS asks for Local Network permission the first time; allow it.

## Files

- `Sources/Qwen/`: `QwenApp.swift` (entry, colors), `ContentView.swift` (top bar), `ChatView.swift` (messages, greeting, composer), `MarkdownView.swift` (reply formatting), `HistoryView.swift` (chat list), `SettingsView.swift`, `Theme.swift` (palette, accent colors), `ChatStore.swift` (chats, streaming, saving), `LlamaClient.swift` (API calls), `ServerSettings.swift`, `WebSearch.swift` (Tavily / Firecrawl / You.com), `Voice.swift` (read aloud, dictation), `Sports.swift` (ESPN scores), `Weather.swift` (forecast), `Memory.swift`, `Converter.swift` (units, time zones), `Instant.swift` (free sources), `RemoteConfig.swift` (settings file), `SearchDecision.swift` (when to search), `ModelRouter.swift` (fast or smart model), `Calculator.swift` (plain math), `Models.swift`.
- `mac/`: `install.sh`, `uninstall.sh`, `start-server.sh`, `control.js` (the Mac side).
- `Qwen-Info.plist`: shown name, version, network settings.
- `Resources/AppIcon.png`: the app icon (1024x1024), set as `iconPath` in `xtool.yml`.
- `.github/workflows/build-ipa.yml`: builds the IPA on every push; `main` publishes the `latest` release.
