#!/bin/sh
# Finds the fastest thread counts for the 4B on this Mac (it runs on the processor, so the count
# matters) and saves them in ~/models/threads.txt for start-fast.sh. Run it once in Terminal:
#   sh ~/.qwen-app/tune-threads.sh
# It pauses the 4B for about 2-3 minutes (the 9B keeps answering), tries a few thread counts on a
# spare port with the same question each time, keeps the fastest for writing (-t) and for reading
# (-tb, which can differ), then starts the 4B again. Delete ~/models/threads.txt to go back.
set -u
BIN="$HOME/.local/bin/llama-server-mc"
MODEL="$HOME/models/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
PORT=8092
DOMAIN="gui/$(id -u)"
FAST=com.hotwheelz3000.qwen-fast
export IMC_DEVICE=MTL0
[ -x "$BIN" ] && [ -f "$MODEL" ] || { echo "Couldn't find llama-server-mc or the 4B model."; exit 1; }
command -v node >/dev/null || { echo "Node isn't installed."; exit 1; }

PHYS=$(sysctl -n hw.physicalcpu 2>/dev/null || echo 6)
LOGI=$(sysctl -n hw.logicalcpu 2>/dev/null || echo "$PHYS")
CANDIDATES=$(printf '%s\n' $((PHYS / 2)) $((PHYS - 2)) "$PHYS" $((PHYS + PHYS / 2)) "$LOGI" \
    | awk -v max="$LOGI" '$1 >= 2 && $1 <= max' | sort -n | uniq)

# About 900 tokens to read and 96 to write: close to a search answer.
TEXT=$(awk 'BEGIN { for (i = 1; i <= 45; i++) printf "Result %d: The Lakers play the Nuggets on Christmas Day at 5 p.m. Pacific in Los Angeles, and tickets start at ninety dollars. ", i }')
BODY=$(node -e 'process.stdout.write(JSON.stringify({prompt: process.argv[1] + "\nSummarize the results in two sentences:", n_predict: 96, ignore_eos: true, temperature: 0, cache_prompt: false}))' "$TEXT")

restore() {
    [ -n "${PID:-}" ] && kill "$PID" 2>/dev/null
    launchctl kickstart "$DOMAIN/$FAST" >/dev/null 2>&1
}
trap restore EXIT INT TERM

echo "Pausing the 4B while testing (the 9B keeps answering)..."
launchctl kill TERM "$DOMAIN/$FAST" >/dev/null 2>&1
sleep 3

RESULTS=""
for t in $CANDIDATES; do
    printf 'Trying %s threads... ' "$t"
    "$BIN" -m "$MODEL" -ngl 0 -t "$t" -tb "$t" -c 4096 --host 127.0.0.1 --port "$PORT" >/tmp/qwen-tune.log 2>&1 &
    PID=$!
    up=0
    for _ in $(seq 1 90); do
        curl -fs "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && { up=1; break; }
        sleep 1
    done
    if [ "$up" = 1 ]; then
        line=$(curl -fs --max-time 240 "http://127.0.0.1:$PORT/completion" -H 'Content-Type: application/json' -d "$BODY" \
            | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const t=JSON.parse(s).timings;console.log(t.prompt_per_second.toFixed(1)+" "+t.predicted_per_second.toFixed(2))}catch{}})')
    else
        line=""
    fi
    kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; PID=""
    if [ -n "$line" ]; then
        set -- $line
        echo "reading $1 tok/s, writing $2 tok/s"
        RESULTS="$RESULTS$t $1 $2
"
    else
        echo "didn't finish, skipped"
    fi
    sleep 2
done

[ -n "$RESULTS" ] || { echo "No test finished; nothing changed."; exit 1; }
T=$(printf '%s' "$RESULTS" | sort -k3 -n -r | head -1 | cut -d' ' -f1)
TB=$(printf '%s' "$RESULTS" | sort -k2 -n -r | head -1 | cut -d' ' -f1)
echo "$T $TB" > "$HOME/models/threads.txt"
echo "Saved: $T threads for writing, $TB for reading (~/models/threads.txt). Starting the 4B again."
