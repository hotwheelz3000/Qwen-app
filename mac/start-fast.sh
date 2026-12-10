#!/bin/sh
# The fast model (Qwen3 4B) on port 8082, on the CPU only so the 9B keeps the 4GB GPU. Run by the com.hotwheelz3000.qwen-fast LaunchAgent.
MODEL="$HOME/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
# Every physical core (6, 8 or 10 on a 2020 iMac): the 4B runs on the CPU, so more cores is faster.
CORES=$(sysctl -n hw.physicalcpu 2>/dev/null || echo 6)
# Two slots (6144 tokens each): one keeps the chat it already read, the other takes the quick
# jobs (search rewrites, result checks, chat titles), so follow-ups don't re-read the whole chat.
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -ngl 0 -t "$CORES" -tb "$CORES" -c 12288 -np 2 --cache-reuse 256 \
    --host 0.0.0.0 --port 8082 --api-key "$KEY"
