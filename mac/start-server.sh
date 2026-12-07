#!/bin/sh
# Starts the Qwen llama server. Run by the com.hotwheelz3000.qwen-server LaunchAgent
# (at login, and when the Qwen app taps Start). Edit MODEL / flags here.
MODEL="$HOME/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -c 16384 -np 1 -b 2048 -ub 1024 --cache-reuse 256 \
    --host 0.0.0.0 --port 8080 --api-key "$KEY"
