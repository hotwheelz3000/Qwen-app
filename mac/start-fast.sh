#!/bin/sh
# The fast model (Qwen3 4B) on port 8082, on the CPU only so the 9B keeps the 4GB GPU. Run by the com.hotwheelz3000.qwen-fast LaunchAgent.
MODEL="$HOME/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
# Every physical core (6, 8 or 10 on a 2020 iMac): the 4B runs on the CPU, so more cores is faster.
CORES=$(sysctl -n hw.physicalcpu 2>/dev/null || echo 6)
T=$CORES; TB=$CORES
# The fastest counts found by tune-threads.sh (writing, then reading), if it has been run.
if [ -f "$HOME/models/threads.txt" ]; then
    read -r t tb < "$HOME/models/threads.txt"
    case "$t" in ''|*[!0-9]*) ;; *) T=$t ;; esac
    case "$tb" in ''|*[!0-9]*) ;; *) TB=$tb ;; esac
fi
# Reusing repeated text (ngram-mod speculative decoding): when an answer repeats words already
# in the chat or the search results, the model checks a guessed run of them in one go instead of
# writing them one at a time. Only if this llama-mc build has it, and not if ~/models/nospec.txt exists.
SPEC=""
ENGINE_DIR=$(dirname "$(readlink "$HOME/.local/bin/llama-server-mc" 2>/dev/null || echo "$HOME/.local/llama-mc/x")")
[ -f "$ENGINE_DIR/llama-server" ] || ENGINE_DIR="$HOME/.local/llama-mc"
if [ ! -f "$HOME/models/nospec.txt" ] && grep -aqs 'spec-ngram-mod-n-match' "$ENGINE_DIR/llama-server" "$ENGINE_DIR"/*.dylib; then
    SPEC="--spec-type ngram-mod --spec-ngram-mod-n-match 16 --spec-ngram-mod-n-min 8 --spec-ngram-mod-n-max 32"
fi
# Two slots (6144 tokens each): one keeps the chat it already read, the other takes the quick
# jobs (search rewrites, result checks, chat titles), so follow-ups don't re-read the whole chat.
echo "4B: $T threads writing, $TB reading${SPEC:+, reusing repeated text}"
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -ngl 0 -t "$T" -tb "$TB" -c 12288 -np 2 --cache-reuse 256 $SPEC \
    --host 0.0.0.0 --port 8082 --api-key "$KEY"
