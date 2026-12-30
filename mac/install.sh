#!/bin/sh
# Installs three LaunchAgents for the Qwen app:
#   com.hotwheelz3000.qwen-server   the smart model (Qwen3.5 9B) on port 8080
#   com.hotwheelz3000.qwen-fast     the fast model (Qwen3 4B) on port 8082
#   com.hotwheelz3000.qwen-control  a small helper on port 8081 the app uses to start/stop both
#   com.hotwheelz3000.qwen-brain    search, model choice and prompts for the app, on port 8083
#   com.hotwheelz3000.qwen-update   checks GitHub at login and every 6 hours and updates the above
# Files go in ~/.qwen-app; logs in ~/Library/Logs/qwen-*.log. Undo with mac/uninstall.sh.
set -eu

fail() { echo "$*" >&2; exit 1; }

REPO=${QWEN_REPO_RAW:-https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac}
DIR="$HOME/.qwen-app"
AGENTS="$HOME/Library/LaunchAgents"
LOGS="$HOME/Library/Logs"
DOMAIN="gui/$(id -u)"
SERVER=com.hotwheelz3000.qwen-server
CONTROL=com.hotwheelz3000.qwen-control
FAST=com.hotwheelz3000.qwen-fast
BRAIN=com.hotwheelz3000.qwen-brain
UPDATE=com.hotwheelz3000.qwen-update

[ -x "$HOME/.local/bin/llama-server-mc" ] || fail "llama-mc isn't installed at ~/.local/bin/llama-server-mc."
[ -f "$HOME/models/key.txt" ] || fail "Missing ~/models/key.txt (the server key)."
NODE=$(command -v node || true)
[ -n "$NODE" ] || fail "Node isn't installed (needed for the control helper)."
NODE_MAJOR=$("$NODE" -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)
[ "$NODE_MAJOR" -ge 18 ] || fail "Node $NODE_MAJOR is too old for the Qwen brain; it needs Node 18 or newer."

if ! launchctl print "$DOMAIN/$SERVER" >/dev/null 2>&1 && lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then
    fail "Port 8080 is in use. Stop the server you started in Terminal (Ctrl-C in its window), then run this again."
fi

mkdir -p "$DIR" "$AGENTS" "$LOGS"
curl -fsSL "$REPO/start-server.sh" -o "$DIR/start-server.sh"
curl -fsSL "$REPO/start-fast.sh" -o "$DIR/start-fast.sh"
curl -fsSL "$REPO/control.js" -o "$DIR/control.js"
curl -fsSL "$REPO/engine.js" -o "$DIR/engine.js"
curl -fsSL "$REPO/brain.js" -o "$DIR/brain.js"
curl -fsSL "$REPO/update.sh" -o "$DIR/update.sh"
curl -fsSL "$REPO/tune-threads.sh" -o "$DIR/tune-threads.sh"
chmod 755 "$DIR/start-server.sh" "$DIR/start-fast.sh" "$DIR/update.sh"

cat > "$AGENTS/$SERVER.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$SERVER</string>
    <key>ProgramArguments</key>
    <array><string>/bin/sh</string><string>$DIR/start-server.sh</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><false/>
    <key>StandardOutPath</key><string>$LOGS/qwen-server.log</string>
    <key>StandardErrorPath</key><string>$LOGS/qwen-server.log</string>
</dict>
</plist>
PLIST

cat > "$AGENTS/$FAST.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$FAST</string>
    <key>ProgramArguments</key>
    <array><string>/bin/sh</string><string>$DIR/start-fast.sh</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><false/>
    <key>StandardOutPath</key><string>$LOGS/qwen-fast.log</string>
    <key>StandardErrorPath</key><string>$LOGS/qwen-fast.log</string>
</dict>
</plist>
PLIST

cat > "$AGENTS/$CONTROL.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$CONTROL</string>
    <key>ProgramArguments</key>
    <array><string>$NODE</string><string>$DIR/control.js</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>StandardOutPath</key><string>$LOGS/qwen-control.log</string>
    <key>StandardErrorPath</key><string>$LOGS/qwen-control.log</string>
</dict>
</plist>
PLIST

cat > "$AGENTS/$BRAIN.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$BRAIN</string>
    <key>ProgramArguments</key>
    <array><string>$NODE</string><string>$DIR/brain.js</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>StandardOutPath</key><string>$LOGS/qwen-brain.log</string>
    <key>StandardErrorPath</key><string>$LOGS/qwen-brain.log</string>
</dict>
</plist>
PLIST

cat > "$AGENTS/$UPDATE.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$UPDATE</string>
    <key>ProgramArguments</key>
    <array><string>/bin/sh</string><string>$DIR/update.sh</string></array>
    <key>EnvironmentVariables</key>
    <dict><key>PATH</key><string>$(dirname "$NODE"):/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
    <key>RunAtLoad</key><true/>
    <key>StartInterval</key><integer>21600</integer>
    <key>StandardOutPath</key><string>$LOGS/qwen-update.log</string>
    <key>StandardErrorPath</key><string>$LOGS/qwen-update.log</string>
</dict>
</plist>
PLIST

# Unload each agent, wait until launchd has really let go (a running server takes a moment
# to stop; loading again too soon fails with "Bootstrap failed: 5"), then load it again.
for label in $FAST $SERVER $CONTROL $BRAIN $UPDATE; do
    launchctl bootout "$DOMAIN/$label" 2>/dev/null || true
    tries=0
    while launchctl print "$DOMAIN/$label" >/dev/null 2>&1 && [ $tries -lt 20 ]; do
        sleep 0.5
        tries=$((tries + 1))
    done
    loaded=0
    for attempt in 1 2 3; do
        if launchctl bootstrap "$DOMAIN" "$AGENTS/$label.plist" 2>/dev/null; then
            loaded=1
            break
        fi
        sleep 2
    done
    [ $loaded -eq 1 ] || fail "Couldn't load $label. Run this script again; if it still fails, restart the Mac and run it once more."
done

echo "Installed. Both models are starting now (the 9B about 15 seconds after the 4B) and start by themselves at every login."
echo "Smart 9B: port 8080. Fast 4B: port 8082. Helper: port 8081. Brain: port 8083."
echo "Updates download from GitHub by themselves at login and every 6 hours."
echo "Logs: ~/Library/Logs/qwen-server.log, qwen-fast.log, qwen-control.log, qwen-brain.log, qwen-update.log"
