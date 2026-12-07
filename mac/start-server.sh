#!/bin/sh
# The smart model (Qwen3.5 9B) on port 8080. Run by the com.hotwheelz3000.qwen-server LaunchAgent.
# Waits a moment at login so the fast model (start-fast.sh) is up first.
# With the vision file (downloaded by install.sh) it also reads photos; the vision part runs on the
# CPU so the 4GB GPU stays for the model itself.
MODEL="$HOME/models/Qwen3.5-9B-Q4_K_M.gguf"
MMPROJ="$HOME/models/mmproj-Qwen3.5-9B-F16.gguf"
SERVER="$HOME/.local/bin/llama-server-mc"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
sleep 15

set -- -m "$MODEL" -c 16384 -np 1 -b 2048 -ub 1024 --cache-reuse 256 \
    --chat-template-kwargs '{"enable_thinking":false}' --temp 0.7 --top-p 0.8 --top-k 20 \
    --host 0.0.0.0 --port 8080 --api-key "$KEY"
HELP=$("$SERVER" --help 2>&1 || true)
if [ -f "$MMPROJ" ] && printf '%s' "$HELP" | grep -q -- '--mmproj'; then
    set -- "$@" --mmproj "$MMPROJ"
    if printf '%s' "$HELP" | grep -q -- '--no-mmproj-offload'; then
        set -- "$@" --no-mmproj-offload
    fi
    echo "Vision on: $MMPROJ"
else
    echo "Vision off (no vision file, or this llama-server has no --mmproj)."
fi
exec "$SERVER" "$@"
