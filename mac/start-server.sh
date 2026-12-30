#!/bin/sh
# The smart model (Qwen3.5 9B) on port 8080. Run by the com.hotwheelz3000.qwen-server LaunchAgent.
# Waits a moment at login so the fast model (start-fast.sh) gets the GPU first.
# Which copy of the 9B: the one named in ~/models/9b.txt (e.g. Qwen3.5-9B-UD-IQ3_XXS.gguf, the
# smaller, faster copy), else the usual Q4_K_M. Delete 9b.txt to go back.
MODEL="$HOME/models/Qwen3.5-9B-Q4_K_M.gguf"
if [ -f "$HOME/models/9b.txt" ]; then
    CHOICE="$HOME/models/$(tr -d '[:space:]' < "$HOME/models/9b.txt")"
    [ -f "$CHOICE" ] && MODEL="$CHOICE"
fi
echo "9B model: $MODEL"
KEY=$(tr -d '[:space:]' < "$HOME/models/key.txt")
export IMC_DEVICE=MTL0
# Reusing repeated text (ngram-mod speculative decoding): when an answer repeats words already
# in the chat or the search results, the model checks a guessed run of them in one go instead of
# writing them one at a time. Only if this llama-mc build has it, and not if ~/models/nospec.txt exists.
SPEC=""
ENGINE_DIR=$(dirname "$(readlink "$HOME/.local/bin/llama-server-mc" 2>/dev/null || echo "$HOME/.local/llama-mc/x")")
[ -f "$ENGINE_DIR/llama-server" ] || ENGINE_DIR="$HOME/.local/llama-mc"
if [ ! -f "$HOME/models/nospec.txt" ] && grep -aqs 'spec-ngram-mod-n-match' "$ENGINE_DIR/llama-server" "$ENGINE_DIR"/*.dylib; then
    SPEC="--spec-type ngram-mod --spec-ngram-mod-n-match 16 --spec-ngram-mod-n-min 8 --spec-ngram-mod-n-max 32"
fi
sleep 15
# Two slots (8192 tokens each): one keeps the chat it already read, the other takes the quick
# jobs, so follow-ups don't re-read the whole chat.
exec "$HOME/.local/bin/llama-server-mc" -m "$MODEL" -c 16384 -np 2 -b 2048 -ub 1024 --cache-reuse 256 $SPEC \
    --chat-template-kwargs '{"enable_thinking":false}' --temp 0.7 --top-p 0.8 --top-k 20 \
    --host 0.0.0.0 --port 8080 --api-key "$KEY"
