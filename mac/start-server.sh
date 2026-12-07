#!/bin/sh
# The smart model (Qwen3.5 9B) on port 8080. Run by the com.hotwheelz3000.qwen-server LaunchAgent.
# Waits a moment at login so the fast model (start-fast.sh) gets the GPU first.
MODEL="$HOME/models/Qwen3.5-9B-Q4_K_M.gguf"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
sleep 15
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -c 16384 -np 1 -b 2048 -ub 1024 --cache-reuse 256 \
    --chat-template-kwargs '{"enable_thinking":false}' --temp 0.7 --top-p 0.8 --top-k 20 \
    --host 0.0.0.0 --port 8080 --api-key "$KEY"
