#!/bin/sh
# Removes the Qwen LaunchAgents (stops the server and the control helper). Leaves ~/models alone.
DOMAIN="gui/$(id -u)"
for label in com.hotwheelz3000.qwen-server com.hotwheelz3000.qwen-fast com.hotwheelz3000.qwen-control \
             com.hotwheelz3000.qwen-brain com.hotwheelz3000.qwen-update; do
    launchctl bootout "$DOMAIN/$label" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/$label.plist"
done
rm -rf "$HOME/.qwen-app"
echo "Removed. Start the server by hand again with llama-server-mc if you need it."
