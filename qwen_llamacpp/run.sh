#!/usr/bin/env bash
# Entrypoint of the "Qwen3.5 Local Chat (llama.cpp)" Home Assistant app.
#
#   1. reads the options the Supervisor wrote to /data/options.json
#   2. downloads the GGUF model once into /data/models (resumable)
#   3. starts llama-server (web chat UI + OpenAI-compatible API on port 8080)
#
# For testing outside Home Assistant these can be overridden in the environment:
#   OPTIONS_FILE, DATA_DIR, LLAMA_SERVER_BIN, HF_BASE_URL, PROGRESS_INTERVAL

set -euo pipefail

OPTIONS_FILE="${OPTIONS_FILE:-/data/options.json}"
DATA_DIR="${DATA_DIR:-/data}"
LLAMA_SERVER_BIN="${LLAMA_SERVER_BIN:-/app/llama-server}"
HF_BASE_URL="${HF_BASE_URL:-https://huggingface.co}"
PROGRESS_INTERVAL="${PROGRESS_INTERVAL:-30}"
PORT=8080
PROGRESS_PID=""
ERRFILE=""

log()  { printf '[qwen-app] %s\n' "$*"; }
warn() { printf '[qwen-app] WARNING: %s\n' "$*" >&2; }
die()  { printf '[qwen-app] ERROR: %s\n' "$*" >&2; exit 1; }

cleanup() {
  if [ -n "$PROGRESS_PID" ]; then
    kill "$PROGRESS_PID" 2>/dev/null || true
  fi
  if [ -n "$ERRFILE" ]; then
    rm -f "$ERRFILE"
  fi
}
trap cleanup EXIT

[ -r "$OPTIONS_FILE" ] || die "Options file $OPTIONS_FILE not found."

# Print one option as plain text, or nothing if it is missing or null.
# (Deliberately not "// empty": that would also swallow the boolean false.)
opt() {
  jq -r --arg k "$1" '.[$k] | if . == null then "" else tostring end' "$OPTIONS_FILE"
}

MODEL_REPO="$(opt model_repo)"
MODEL_FILE="$(opt model_file)"
THINKING="$(opt thinking)"
REASONING_BUDGET="$(opt reasoning_budget)"
CTX_SIZE="$(opt context_size)"
THREADS="$(opt threads)"
CACHE_MB="$(opt prompt_cache_mb)"
IDLE_SLEEP="$(opt idle_sleep_seconds)"
TEMPERATURE="$(opt temperature)"
TOP_P="$(opt top_p)"
API_KEY="$(opt api_key)"
EXTRA_ARGS="$(opt extra_args)"

# Same defaults as config.yaml, as a safety net if a key is missing.
: "${MODEL_REPO:=unsloth/Qwen3.5-2B-GGUF}"
: "${MODEL_FILE:=Qwen3.5-2B-Q8_0.gguf}"
: "${THINKING:=false}"
: "${REASONING_BUDGET:=1024}"
: "${CTX_SIZE:=8192}"
: "${THREADS:=2}"
: "${CACHE_MB:=512}"
: "${IDLE_SLEEP:=900}"

# ---------------------------------------------------------------- validation
repo_re='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
file_re='^[A-Za-z0-9._-]+\.gguf$'
num_re='^[0-9]+(\.[0-9]+)?$'
uint_re='^[0-9]+$'

[[ $MODEL_REPO =~ $repo_re && $MODEL_REPO != *..* ]] \
  || die "Option 'model_repo' must look like owner/name, got '$MODEL_REPO'."
[[ $MODEL_FILE =~ $file_re && $MODEL_FILE != *..* ]] \
  || die "Option 'model_file' must be a plain file name ending in .gguf, got '$MODEL_FILE'."
case "$THINKING" in
  true|false) ;;
  *) die "Option 'thinking' must be true or false, got '$THINKING'." ;;
esac
for pair in "reasoning_budget:$REASONING_BUDGET" "context_size:$CTX_SIZE" \
            "threads:$THREADS" "prompt_cache_mb:$CACHE_MB" \
            "idle_sleep_seconds:$IDLE_SLEEP"; do
  [[ ${pair#*:} =~ $uint_re ]] \
    || die "Option '${pair%%:*}' must be a whole number, got '${pair#*:}'."
done
if [ -n "$TEMPERATURE" ] && ! [[ $TEMPERATURE =~ $num_re ]]; then
  die "Option 'temperature' must be a number, got '$TEMPERATURE'."
fi
if [ -n "$TOP_P" ] && ! [[ $TOP_P =~ $num_re ]]; then
  die "Option 'top_p' must be a number, got '$TOP_P'."
fi

# ------------------------------------------------------------------ CPU info
cpu_model="$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//' || true)"
cpu_flags="$(grep -m1 '^flags' /proc/cpuinfo 2>/dev/null || true)"
simd=""
for f in sse4_2 avx avx2 fma f16c avx512f; do
  case " $cpu_flags " in *" $f "*) simd="$simd $f" ;; esac
done
log "CPU: ${cpu_model:-unknown} | SIMD:${simd:- none of sse4_2/avx/avx2/fma/f16c/avx512f}"

# ------------------------------------------------------------- model download
MODEL_DIR="$DATA_DIR/models"
MODEL_PATH="$MODEL_DIR/$MODEL_FILE"
mkdir -p "$MODEL_DIR"

list_gguf_files() {
  local names n
  names="$(curl -fsSL --max-time 60 "$HF_BASE_URL/api/models/$MODEL_REPO" 2>/dev/null \
    | jq -r '.siblings[]?.rfilename | select(endswith(".gguf")) | select(contains("mmproj") | not)' 2>/dev/null \
    | sort || true)"
  if [ -n "$names" ]; then
    warn "GGUF files available in $MODEL_REPO:"
    while IFS= read -r n; do warn "  $n"; done <<< "$names"
  else
    warn "Could not list the files of $MODEL_REPO."
  fi
}

download_model() {
  local url="$HF_BASE_URL/$MODEL_REPO/resolve/main/$MODEL_FILE"
  local part="$MODEL_PATH.part"
  local code detail magic rc=0

  log "Model file not found locally, fetching $MODEL_FILE from $MODEL_REPO ..."

  # Ask first (without following redirects, so a 302 to the CDN counts as "exists")
  # to give a clear message for a wrong name instead of a bare curl error.
  ERRFILE="$(mktemp)"
  code="$(curl -sS -I -o /dev/null -w '%{http_code}' --max-time 60 \
            --retry 3 --retry-delay 3 --retry-connrefused "$url" 2>"$ERRFILE" || true)"
  case "$code" in
    200|301|302|303|307|308) ;;
    404)
      warn "The file '$MODEL_FILE' does not exist in $MODEL_REPO."
      list_gguf_files
      die "Set the 'model_file' option to one of the files listed above and start the app again."
      ;;
    401|403)
      die "Hugging Face refused access to $MODEL_REPO (HTTP $code). The repository name is wrong, or it is private or gated. Check the 'model_repo' option."
      ;;
    *)
      detail="$(tr '\n' ' ' < "$ERRFILE")"
      die "Could not reach Hugging Face (HTTP status ${code:-none}${detail:+, $detail}). Check the Internet connection of Home Assistant and start the app again."
      ;;
  esac
  rm -f "$ERRFILE"
  ERRFILE=""

  log "Downloading (about 1-3 GB depending on the file, progress is logged every ${PROGRESS_INTERVAL} s) ..."
  (
    # sleep's output is redirected so that a sleep left over after the kill
    # below does not keep the app's log pipe open.
    while sleep "$PROGRESS_INTERVAL" >/dev/null 2>&1; do
      if [ -f "$part" ]; then
        log "  ... $(( $(stat -c %s "$part") / 1048576 )) MiB downloaded so far"
      fi
    done
  ) &
  PROGRESS_PID=$!

  curl -fL --silent --show-error -C - --retry 5 --retry-delay 5 --retry-connrefused \
       -o "$part" "$url" || rc=$?

  kill "$PROGRESS_PID" 2>/dev/null || true
  wait "$PROGRESS_PID" 2>/dev/null || true
  PROGRESS_PID=""

  [ "$rc" -eq 0 ] \
    || die "Download failed (curl exit code $rc). Start the app again to resume where it stopped."

  # A GGUF file starts with the four bytes "GGUF". This catches an HTML error
  # page or any other wrong file before llama.cpp tries to load it.
  magic="$(head -c 4 "$part" 2>/dev/null || true)"
  if [ "$magic" != "GGUF" ]; then
    rm -f "$part"
    die "The downloaded file is not a GGUF model file and was deleted. Check the 'model_repo' and 'model_file' options."
  fi

  mv -f "$part" "$MODEL_PATH"
  log "Download finished: $(( $(stat -c %s "$MODEL_PATH") / 1048576 )) MiB stored in $MODEL_DIR."
}

if [ -s "$MODEL_PATH" ]; then
  log "Using the stored model $MODEL_FILE."
else
  download_model
fi

# ------------------------------------------------------ sampling and reasoning
# Settings recommended by the Qwen team for Qwen3.5: one set for normal answers,
# one for thinking mode. temperature and top_p can be overridden in the options.
if [ "$THINKING" = "true" ]; then
  DEF_TEMP="1.0"; DEF_TOP_P="0.95"
else
  DEF_TEMP="0.7"; DEF_TOP_P="0.8"
fi
TEMP="${TEMPERATURE:-$DEF_TEMP}"
TOPP="${TOP_P:-$DEF_TOP_P}"

# The option uses 0 for "no limit"; llama-server uses -1 for that.
if [ "$REASONING_BUDGET" = "0" ]; then BUDGET=-1; else BUDGET="$REASONING_BUDGET"; fi

# Model name shown by the API: repository name without "-GGUF", lower case.
ALIAS="${MODEL_REPO#*/}"
ALIAS="${ALIAS%-GGUF}"
ALIAS="${ALIAS%-gguf}"
ALIAS="$(printf '%s' "$ALIAS" | tr '[:upper:]' '[:lower:]')"

ARGS=(
  --model "$MODEL_PATH"
  --alias "$ALIAS"
  --host 0.0.0.0
  --port "$PORT"
  --ctx-size "$CTX_SIZE"
  --parallel 1
  --threads "$THREADS"
  --cache-ram "$CACHE_MB"
  --jinja
  --temp "$TEMP"
  --top-p "$TOPP"
  --top-k 20
  --min-p 0
  --presence-penalty 1.5
)

if [ "$THINKING" = "true" ]; then
  ARGS+=(--reasoning on --reasoning-budget "$BUDGET")
  if [ "$CTX_SIZE" -lt 8192 ]; then
    warn "Thinking mode is on but context_size is only $CTX_SIZE. Thinking uses many tokens, use at least 8192 or answers may be cut off."
  fi
else
  ARGS+=(--reasoning off)
fi

if [ "$IDLE_SLEEP" -gt 0 ]; then
  ARGS+=(--sleep-idle-seconds "$IDLE_SLEEP")
fi

if [ -n "$API_KEY" ]; then
  ARGS+=(--api-key "$API_KEY")
fi

if [ -n "$EXTRA_ARGS" ]; then
  # Plain whitespace splitting, no quoting support (documented in the options).
  read -r -a EXTRA <<< "$EXTRA_ARGS"
  if [ "${#EXTRA[@]}" -gt 0 ]; then
    ARGS+=("${EXTRA[@]}")
  fi
fi

# ---------------------------------------------------------------------- start
log "Model:    $MODEL_REPO / $MODEL_FILE (served as '$ALIAS')"
if [ "$THINKING" = "true" ]; then
  log "Thinking: on, limit $BUDGET tokens (-1 = unlimited)"
else
  log "Thinking: off"
fi
log "Sampling: temp=$TEMP top_p=$TOPP top_k=20 min_p=0 presence_penalty=1.5"
log "Runtime:  context $CTX_SIZE tokens, $THREADS thread(s), prompt cache $CACHE_MB MiB, unload after idle ${IDLE_SLEEP}s"
if [ -n "$API_KEY" ]; then log "API key:  set"; fi
log "Starting llama-server on port $PORT. Loading the model can take a few minutes on slow hardware; wait for the 'server is listening' line."

exec "$LLAMA_SERVER_BIN" "${ARGS[@]}"
