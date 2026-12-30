#!/bin/sh
# Keeps the Mac side of Qwen up to date: downloads the latest scripts from GitHub and restarts
# only what changed. Run by the com.hotwheelz3000.qwen-update LaunchAgent at login and every
# 6 hours, so fixes reach the Mac with no Terminal.
REPO=${QWEN_REPO_RAW:-https://raw.githubusercontent.com/hotwheelz3000/Qwen-app/main/mac}
DIR="$HOME/.qwen-app"
DOMAIN="gui/$(id -u)"
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

# Download one file. GitHub's file server sometimes refuses this Mac (503s) while the rest of
# GitHub works, so on a failure try GitHub's API (another server, not cached), then the jsDelivr
# mirror. Every copy still has to pass the syntax check below before it replaces anything.
API=https://api.github.com/repos/hotwheelz3000/Qwen-app/contents/mac
MIRROR=https://cdn.jsdelivr.net/gh/hotwheelz3000/Qwen-app@main/mac
fetch() {
    curl -fsSL --retry 2 --max-time 30 "$REPO/$1" -o "$2" 2>/dev/null && return 0
    [ -n "$QWEN_REPO_RAW" ] && return 1
    curl -fsSL --max-time 30 -H 'Accept: application/vnd.github.raw' "$API/$1?ref=main" -o "$2" 2>/dev/null && return 0
    curl -fsSL --max-time 30 "$MIRROR/$1" -o "$2" 2>/dev/null
}

echo "$(date) checking for updates"
# file  agent to restart when it changes
# (engine.js first: the brain restarted for it, or for brain.js, must find the new engine in place.)
for pair in "engine.js:com.hotwheelz3000.qwen-brain" "brain.js:com.hotwheelz3000.qwen-brain" \
            "control.js:com.hotwheelz3000.qwen-control" \
            "start-fast.sh:com.hotwheelz3000.qwen-fast" "start-server.sh:com.hotwheelz3000.qwen-server" \
            "tune-threads.sh:" "update.sh:"; do
    file=${pair%%:*}
    agent=${pair#*:}
    fetch "$file" "$TMP/$file" || { echo "couldn't download $file"; continue; }
    [ -s "$TMP/$file" ] || continue
    if ! cmp -s "$TMP/$file" "$DIR/$file"; then
        # A broken download or a syntax error must never replace a working file.
        case "$file" in
            *.js) node --check "$TMP/$file" 2>/dev/null || { echo "skipping $file (doesn't parse)"; continue; } ;;
            *.sh) sh -n "$TMP/$file" 2>/dev/null || { echo "skipping $file (doesn't parse)"; continue; } ;;
        esac
        # Swap the file in with a rename: a script that's running (this one included) keeps
        # reading its old copy instead of the new bytes mid-run.
        cp "$TMP/$file" "$DIR/.$file.new" && chmod 755 "$DIR/.$file.new" && mv -f "$DIR/.$file.new" "$DIR/$file"
        echo "updated $file"
        [ -n "$agent" ] || continue
        launchctl print "$DOMAIN/$agent" >/dev/null 2>&1 || continue
        if [ "$agent" = "com.hotwheelz3000.qwen-control" ] && [ -n "$QWEN_FROM_CONTROL" ]; then
            # Run from the app through the helper itself: restart it a moment later, after it has
            # answered the app. (KeepAlive brings it back even if this is cut short.)
            (sleep 3; launchctl kickstart -k "$DOMAIN/$agent") >/dev/null 2>&1 &
        else
            launchctl kickstart -k "$DOMAIN/$agent"
        fi
    fi
done
