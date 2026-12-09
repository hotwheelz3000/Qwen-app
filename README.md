# Qwen

An iPhone chat app for the local model running on my iMac with [llama-mc](https://github.com/buyddy/llama-mc) (`llama-server`). Built with [xtool](https://xtool.sh) from my iOS app template; GitHub Actions builds an unsigned `.ipa` and publishes `main`'s builds as the `latest` release.

## What it does

- Opens on a greeting with the message box ready; the chat starts on the first send. The pencil button starts a new chat, the menu button lists past chats (tap to open, swipe to delete).
- Chats with the server's OpenAI-style API (`/v1/chat/completions`) and streams replies as they're written. The send button turns into Stop while a reply comes in.
- Replies show formatted: headings, lists, quotes and code blocks (with a Copy button). Under each reply: copy, read aloud, 👎 (saves the question and what the brain did to `~/.qwen-app/feedback.jsonl` on the Mac and copies a report to paste to Claude), and retry on the last one.
- Web search: with **Always search** on (the default), every question checks the web first except writing jobs and small talk; off, it searches only when a question looks like it needs current info (names, news, events, prices). Questions about something that happened (closing, traded, died, lawsuit…) search the news first. Naming a site searches only that site, with or without ".com" ("on Reddit", "reviews on Yelp"); reviews and opinion questions ("best headphones", "is X worth it") also read Reddit threads, while "best" about something measurable ("best state to grow strawberries", "best time to visit") is treated as a fact; recipes and steps fetch the full page. Short follow-ups ("from the web", "what about X") search together with the previous question unless they name their own subject. Providers: Tavily, then Firecrawl, then You.com, whichever has a key. A sources pill under the reply lists the results. Today's date is always sent.
- Scores come straight from ESPN's scoreboard feed (NBA, WNBA, NFL, MLB, NHL, college football and basketball): every game, exact, in about a second, no Mac needed, with top scorers / rebounds / assists when asked. Player questions ("how many points did Steph Curry score tonight") read ESPN's box scores and name the game. "Next game" works with or without a team ("when is the next NBA game", "next Warriors game"), with start times in your time zone, 12-hour; when tonight's games are all over, the next ones are listed underneath. A follow-up like "what about tomorrow?" stays on the same topic. If ESPN fails, web search answers instead.
- Time words: past ("last night", "who won"), now, next ("next", "upcoming", "when is", "release date") or a day ("tonight", "tomorrow", "Friday", "this weekend", "next week", "the day after"), read in the phone's time zone. Before 5 a.m., "tonight" still means the evening that just ended; "tomorrow" is always the next calendar day. "What's next" web questions search for upcoming dates and never answer with one that has passed.
- Settings file on GitHub (`config/app.json`): extra search words, prompt lines and limits, read at launch, so small tweaks need no new build.
- One engine (`mac/engine.js`) makes every decision about a question: what kind of message it is, its timing, whether weather, ESPN or another free source answers it, whether and how to search, how results are ranked, and what the model is told. The Mac brain (`mac/brain.js`, port 8083) and the app (JavaScriptCore, `Engine.swift`) both run that same file, so they can't disagree. The app carries a built-in copy and picks up newer ones from GitHub when it opens (after a self-test), and `mac/update.sh` updates the Mac at login and every 6 hours, so most fixes need no new build. Without the brain (not installed, restarting) the app runs the engine's search itself.
- More instant free sources: currency (Frankfurter / ECB rates), dictionary (Free Dictionary API), US holidays (Nager.Date plus common observances), TV episodes and tonight's schedule (TVmaze), latest releases and "who sings" (iTunes Search), short Wikipedia summaries for "who is / what is".
- ESPN also covers soccer (Premier League, MLS, Champions League, La Liga, Serie A, Bundesliga, Ligue 1, Liga MX), Formula 1 and UFC.
- Weather straight from Open-Meteo, with sunrise, sunset, UV and air quality (free, no key): today, tomorrow, a weekday, the weekend or the week, for the city you name or the one in Memory. About a second, no Mac needed.
- Memory: "remember …", "forget …", "what do you remember?" in chat, or the Memory section in Settings. Kept on the phone and sent with each question; your city is used for the weather.
- Conversation: each message is read as a reaction, a question about the last answer, a follow-up, or a new subject; the first two are answered from the chat with no search. A clear new question is decided by rules alone (fast); when the rules can't tell, the brain asks the fast model. A follow-up ("what about tomorrow?", "the next day?") keeps the earlier question's topic and source; a message that names its own source ("what about the Lakers game" after weather) goes there instead.
- Search playbook: every question gets one type (recipe, event, scores, local, upcoming, product, explain, site, fact) and that type's plan decides the search: date in the query, news first, pages to read, freshness check, Tavily's thorough mode, Reddit, city, and which model answers. The engine runs the search one step at a time ("search this", "ask the model this", "read this page", "done"), and searches that don't depend on each other run together: the main search and the Reddit search, then any extra searches for thin, stale or site-less results. Every result is labeled official, reference, news, specialist, web or forum, and each type ranks the kinds it trusts first (facts: .gov/.edu and references; events: news; products: reviewers plus Reddit). Facts never rest on forum posts, and if nothing trusted comes back there's one more search on trusted sites only. Off-topic results and the same story syndicated on several sites are dropped. Before answering a fact, explanation, news or what's-next question, the fast model checks the results the way Claude does: if they don't cover every part with the actual name, number or date, it reads the best page in full or searches again for what's missing, up to two extra rounds; results that clearly cover it skip the check. An answer that gives up ("I couldn't find…") is held back and searched again before you see it. Answers lead with the answer, then the reason with a few specifics, then a short line of context and, when it helps, a practical tip for you; no hype words. `scripts/test-engine.js` runs every reported problem and real question through the engine on every push (with a pretend web for the search steps), and the build stops if one would go wrong; every bad answer becomes a new case there.
- Update Mac now (Settings → Server): runs the Mac's updater right away through the helper and shows what changed.
- The status line shows BRAIN when the Mac brain is answering.
- Conversions and time zones answered instantly on the phone: "5 miles in km", "350F to C", "2 cups in ml", "what time is it in Tokyo", "3pm LA in London".
- Length button (left of the message box) cycles Off → Detailed (a full answer from the 9B) → Deep research (the Mac brain plans 4-5 searches, reads up to 5 whole articles and the 9B writes an organized answer; about 1-2 minutes).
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
- `com.hotwheelz3000.qwen-fast` runs `~/.qwen-app/start-fast.sh`: the fast model, Qwen3 4B, on the CPU with every physical core (the 9B keeps the 4 GB GPU), on port 8082.
- Both start at login (the 9B 15 seconds after the 4B). Edit models or flags in those scripts.
- `com.hotwheelz3000.qwen-control` runs `~/.qwen-app/control.js` with Node on port 8081. The app uses it for Start / Stop / Restart (both models) (Settings, and a Start button on the home screen when the server is stopped). It also runs the updater for **Update Mac now**. It needs the same key as the server and can only run those launchctl commands and `update.sh`.
- `com.hotwheelz3000.qwen-brain` runs `~/.qwen-app/brain.js` (with `engine.js` beside it) on port 8083 (search, model choice, prompts; keeps the Mac awake while plugged in).
- `com.hotwheelz3000.qwen-update` runs `~/.qwen-app/update.sh` at login and every 6 hours: downloads newer scripts from `main`, checks they parse, swaps them in and restarts only what changed.
- Logs: `~/Library/Logs/qwen-server.log`, `qwen-fast.log`, `qwen-control.log`, `qwen-brain.log`, `qwen-update.log`.
- Remove everything: `curl -fsSL https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac/uninstall.sh | sh`

The app uses plain `http` on the home network, allowed by `NSAllowsLocalNetworking` in `Qwen-Info.plist`. iOS asks for Local Network permission the first time; allow it.

## Files

- `Sources/Qwen/`: `QwenApp.swift` (entry, colors), `ContentView.swift` (top bar), `ChatView.swift` (messages, greeting, composer), `MarkdownView.swift` (reply formatting), `HistoryView.swift` (chat list), `SettingsView.swift`, `Theme.swift` (palette, accent colors), `ChatStore.swift` (chats, streaming, saving), `LlamaClient.swift` (API calls), `ServerSettings.swift`, `Engine.swift` (runs the engine), `EngineSource.swift` (the built-in engine, generated by `scripts/embed-engine.js`), `WebSearch.swift` (Tavily / Firecrawl / You.com, carries out the engine's search steps), `Voice.swift` (read aloud, dictation), `Sports.swift` (ESPN scores), `Weather.swift` (forecast), `Memory.swift`, `Converter.swift` (units, time zones), `Instant.swift` (free sources), `RemoteConfig.swift` (settings file), `Calculator.swift` (plain math), `Models.swift`.
- `mac/`: `install.sh`, `uninstall.sh`, `start-server.sh`, `start-fast.sh`, `control.js`, `engine.js` (every decision, shared with the app), `brain.js` (carries out the engine on the Mac), `update.sh` (the Mac side).
- `config/app.json`: settings the app reads from GitHub at launch (extra search words, prompt lines, limits, ESPN and brain on/off).
- `Qwen-Info.plist`: shown name, version, network settings.
- `Resources/AppIcon.png`: the app icon (1024x1024), set as `iconPath` in `xtool.yml`.
- `.github/workflows/build-ipa.yml`: builds the IPA on every push; `main` publishes the `latest` release.
