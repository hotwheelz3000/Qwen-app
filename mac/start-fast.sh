#!/bin/sh
# The fast model (Qwen3 4B) on port 8082, on the CPU only so the 9B keeps the 4GB GPU. Run by the com.hotwheelz3000.qwen-fast LaunchAgent.
MODEL="$HOME/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -ngl 0 -t 6 -c 8192 -np 1 --cache-reuse 256 \
    --host 0.0.0.0 --port 8082 --api-key "$KEY"
