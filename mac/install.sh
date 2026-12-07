#!/bin/sh
# Installs two LaunchAgents for the Qwen app:
#   com.hotwheelz3000.qwen-server   the llama server (starts at login; the app can start/stop it)
#   com.hotwheelz3000.qwen-control  a small helper on port 8081 the app talks to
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

[ -x "$HOME/.local/bin/llama-server-mc" ] || fail "llama-mc isn't installed at ~/.local/bin/llama-server-mc."
[ -f "$HOME/models/key.txt" ] || fail "Missing ~/models/key.txt (the server key)."
NODE=$(command -v node || true)
[ -n "$NODE" ] || fail "Node isn't installed (needed for the control helper)."

if ! launchctl print "$DOMAIN/$SERVER" >/dev/null 2>&1 && lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then
    fail "Port 8080 is in use. Stop the server you started in Terminal (Ctrl-C in its window), then run this again."
fi

mkdir -p "$DIR" "$AGENTS" "$LOGS"
curl -fsSL "$REPO/start-server.sh" -o "$DIR/start-server.sh"
curl -fsSL "$REPO/control.js" -o "$DIR/control.js"
chmod 755 "$DIR/start-server.sh"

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

for label in $SERVER $CONTROL; do
    launchctl bootout "$DOMAIN/$label" 2>/dev/null || true
    launchctl bootstrap "$DOMAIN" "$AGENTS/$label.plist"
done

echo "Installed. The server is starting now and will start by itself at every login."
echo "Control helper: port 8081. Logs: ~/Library/Logs/qwen-server.log and qwen-control.log"
