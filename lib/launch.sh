# Shared logic for the sandboxed launchers (qwen4-35b-a3b.sh,
# qwen3.8-flash-next.sh). Sourced, never executed. Expects CONFIG_DIR.
#
# Written for the bash 3.2 that macOS ships: no mapfile, no associative arrays,
# and empty arrays are expanded as ${a[@]+"${a[@]}"} to survive `set -u`.
#
# What this enforces, and why, is documented in README.md under "Isolation".

llama_die() { echo "Error: $*" >&2; exit 1; }

# Physical path of a file, following every symlink. The sandbox matches on
# resolved paths (/var is /private/var, a Homebrew binary lives in Cellar, an
# old `hf download` symlinks into ~/.cache), and macOS has no realpath(1)
# before 13.
llama_realpath() {
    local p="$1" d l
    while :; do
        d=$(cd -P "$(dirname "$p")" 2>/dev/null && pwd -P) || return 1
        p="${d%/}/$(basename "$p")"
        [[ -L "$p" ]] || break
        l=$(readlink "$p")
        if [[ "$l" == /* ]]; then p="$l"; else p="${d%/}/$l"; fi
    done
    printf '%s\n' "$p"
}

# Sampling profile, then machine-local settings. local.env is read before any
# model path is computed, so LLAMA_MODEL_DIR and LLAMA_QUANT set there apply.
llama_load_config() {  # PROFILE_SET PROFILE
    local dir="$CONFIG_DIR/profiles/$1" file="$CONFIG_DIR/profiles/$1/$2.env"
    if [[ ! -f "$file" ]]; then
        llama_die "unknown profile '$2'. Available: $(ls "$dir" | sed 's/\.env$//' | tr '\n' ' ')"
    fi
    source "$file"
    if [[ -f "$CONFIG_DIR/local.env" ]]; then
        source "$CONFIG_DIR/local.env"
    fi
}

# First shard of a split GGUF. The shard count differs per quant (2 for
# Qwen4-35B-A3B; 3, 4 or 6 for Flash-Next), so it is globbed, not hardcoded.
# llama.cpp finds the remaining shards next to the first one by itself.
llama_first_shard() {  # DIR PREFIX
    local f
    for f in "$1/$2"-00001-of-*.gguf; do
        if [[ -f "$f" ]]; then printf '%s\n' "$f"; return 0; fi
    done
    return 1
}

# Every shard of the set FIRST belongs to, one per line. Warns on a partial
# download rather than leaving it to a tensor-count error at load.
llama_shards() {  # FIRST
    local stem="${1%-00001-of-*}" n="${1##*-of-}" f have=0
    n="${n%.gguf}"
    for f in "$stem"-*-of-"$n".gguf; do
        if [[ -f "$f" ]]; then printf '%s\n' "$f"; have=$((have + 1)); fi
    done
    if (( have != 10#$n )); then
        echo "WARNING: $have of $((10#$n)) shards present for $(basename "$stem")" >&2
    fi
}

# --- Isolation, layer 1: llama-server's own switches --------------------------
#
# Options that would hand the model, or the HTTP client, a way to touch the
# host: built-in tools (read_file, write_file, exec_shell_command, ...), MCP,
# local media, files written or served by the server, model downloads, and the
# router that spawns child servers. Names are from tools/server/README.md at
# v1.1.1. All are off by default; this refuses them from profiles and from the
# command line, so "off by default" becomes "off".
#
# --host and --port are refused too: the bind address is checked below and the
# sandbox pins the port, so both must come from LLAMA_HOST / LLAMA_PORT.
LLAMA_FORBIDDEN_FLAGS=(
    --tools --tools-runtime --allow-unauthenticated-tools
    -ag --agent --ui-agent --mcp-servers-config --mcp-servers-json
    --ui-mcp-proxy --webui-mcp-proxy --ui-mcp-proxy-allow-private-urls
    --media-path --media-allow-private-urls --video-ffmpeg-dir
    --slot-save-path --props --path --log-file --log-prompts-dir
    -lcd --lookup-cache-dynamic
    --models-dir --models-preset
    -mu --model-url -mmu --mmproj-url -dr --docker-repo
    -hf -hfr --hf-repo -hff --hf-file -hfd -hfrd --hf-repo-draft --spec-draft-hf
    --ui --webui --slots --host --port
)

llama_check_args() {  # ARGS...
    local a f
    for a in "$@"; do
        for f in "${LLAMA_FORBIDDEN_FLAGS[@]}"; do
            if [[ "${a%%=*}" == "$f" ]]; then
                llama_die "'$a' is refused by this launcher: it would open the host to the model or its client. See README.md, Isolation."
            fi
        done
    done
}

# Bind address. Loopback unless told otherwise, and never a wildcard: 0.0.0.0
# would serve this unauthenticated API on Wi-Fi/Ethernet too. A VM is served on
# the bridge address (192.168.64.1) only.
llama_resolve_bind() {
    HOST="${LLAMA_HOST:-127.0.0.1}"
    PORT="${LLAMA_PORT:-8001}"
    case "$HOST" in
        ''|0.0.0.0|::|'[::]'|'*')
            llama_die "refusing to bind '$HOST' (every interface). Use 127.0.0.1 or the VM bridge address." ;;
    esac
    [[ "$PORT" =~ ^[0-9]+$ ]] || llama_die "LLAMA_PORT must be a number, got '$PORT'"
}

# Common part of the command line. Call after llama_load_config and
# llama_resolve_bind, with MODEL set. Model scripts append to CMD afterwards.
llama_base_cmd() {
    LLAMA_SERVER="${LLAMA_SERVER:-$(which llama-server 2>/dev/null || echo "$HOME/repositories/llama.cpp/build/bin/llama-server")}"
    [[ -x "$LLAMA_SERVER" ]] || llama_die "llama-server not found at $LLAMA_SERVER (set LLAMA_SERVER)"
    READ_FILES=("$LLAMA_SERVER")
    local f
    while IFS= read -r f; do READ_FILES+=("$f"); done < <(llama_shards "$MODEL")

    CMD=(
        "$LLAMA_SERVER"
        --model "$MODEL"
        --temp "$LLAMA_TEMP"
        --top-p "$LLAMA_TOP_P"
        --top-k "$LLAMA_TOP_K"
        --min-p "$LLAMA_MIN_P"
        --presence-penalty "$LLAMA_PRESENCE_PENALTY"
        --repeat-penalty "$LLAMA_REPEAT_PENALTY"
        --ctx-size "${LLAMA_CTX_SIZE:-${DEFAULT_CTX_SIZE:-65536}}"
    )
    # The Qwen4-architecture model cards keep preserve_thinking ON (it is the
    # template default and they credit it with better KV cache reuse), so
    # unlike qwen3.8-27b.sh this does not pass --no-reasoning-preserve unless
    # asked.
    if [[ "${LLAMA_REASONING_PRESERVE:-1}" == "0" ]]; then
        CMD+=(--no-reasoning-preserve)
    fi
    if [[ "${LLAMA_KV_Q8:-0}" != "0" ]]; then
        CMD+=(--cache-type-k q8_0 --cache-type-v q8_0)
    fi
}

# Adds --mmproj if the projector was downloaded. Passing --mmproj for a missing
# file aborts startup rather than disabling image input.
llama_add_mmproj() {  # FILE [DEFAULT_IMAGE_MIN_TOKENS]
    local min="${LLAMA_IMAGE_MIN_TOKENS:-${2:-}}"
    if [[ -f "$1" ]]; then
        CMD+=(--mmproj "$1")
        READ_FILES+=("$1")
        # A model script passes a default only once its projector has been
        # seen asking for one at load (see README, "Two flags ...").
        if [[ -n "$min" ]]; then
            CMD+=(--image-min-tokens "$min")
        fi
    fi
}

# --- Isolation, layer 2: macOS sandbox (Seatbelt) -----------------------------
#
# Applies even if llama-server itself is compromised (a parser bug reached by a
# request or by a third-party GGUF), which layer 1 cannot promise.
#
# Deny-list on top of (allow default), the same shape Bazel and Nix use,
# because Metal needs IOKit and Mach services that a deny-default profile would
# have to enumerate. Later rules win.
LLAMA_SB_METAL_CACHE='(regex #"^/private/var/folders/[^/]+/[^/]+/C/(llama-server|([^/]+/)?com\.apple\.metal)(/|$)")'

llama_sandbox_profile() {  # SERVER_BIN PORT SCRATCH_DIR READ_DIR...
    local bin="$1" port="$2" scratch="$3" d p
    shift 3
    for d in "$bin" "$scratch" "$@"; do
        case "$d" in *'"'*|*\\*|*$'\n'*) llama_die "path not usable in a sandbox profile: $d" ;; esac
    done
    printf '%s\n' \
        '(version 1)' \
        '(allow default)' \
        '' \
        '; No child processes: no shell, no tools, no ffmpeg for video input.' \
        '(deny process-fork)' \
        '(deny process-exec*)' \
        "(allow process-exec (literal \"$bin\"))" \
        '' \
        '; Cannot ask the system to open apps or URLs, script other apps, read the' \
        '; clipboard, or change preferences.' \
        '(deny lsopen)' \
        '(deny appleevent-send)' \
        '(deny user-preference-write)' \
        '(deny mach-lookup (global-name "com.apple.pasteboard.1"))' \
        '' \
        '; Network: accept connections on the serving port. Nothing outbound, so no' \
        '; image_url fetches, no downloads, no exfiltration.' \
        '(deny network*)' \
        "(allow network-bind (local ip \"*:$port\"))" \
        "(allow network-inbound (local ip \"*:$port\"))" \
        '' \
        "; Writes: a private scratch directory and Metal's shader cache, nothing else." \
        '(deny file-write*)' \
        '(allow file-write* (literal "/dev/null") (literal "/dev/dtracehelper") (regex #"^/dev/tty"))' \
        "(allow file-write* (subpath \"$scratch\"))" \
        "(allow file-write* $LLAMA_SB_METAL_CACHE)" \
        '' \
        '; Reads: system files stay readable (the binary needs its libraries); user' \
        "; data does not. Home directories, external volumes and other processes'" \
        '; temp files are denied, then only what the server loads is re-allowed.' \
        '(deny file-read*' \
        '    (subpath "/Users") (subpath "/Volumes") (subpath "/Network")' \
        '    (subpath "/private/var/root") (subpath "/private/var/folders")' \
        '    (subpath "/private/tmp") (subpath "/Library/Keychains"))' \
        "(allow file-read* (subpath \"$scratch\"))" \
        "(allow file-read* $LLAMA_SB_METAL_CACHE)"
    for d in "$@"; do
        echo "(allow file-read* (subpath \"$d\"))"
        # stat() on the way down to an allowed directory, without listing it
        p="$d"
        while [[ "$p" != "/" && -n "$p" ]]; do
            p=$(dirname "$p")
            echo "(allow file-read-metadata (literal \"$p\"))"
        done
    done | awk '!seen[$0]++'
}

# Directories the server may read: for each file it loads, the directory it is
# named in and the directory its symlink target lives in. Deduplicated.
llama_read_dirs() {  # FILES...
    local f real out=$'\n' d
    for f in "$@"; do
        real=$(llama_realpath "$f") || llama_die "cannot resolve $f"
        for d in "$(cd -P "$(dirname "$f")" && pwd -P)" "$(dirname "$real")"; do
            if [[ "$out" != *$'\n'"$d"$'\n'* ]]; then out+="$d"$'\n'; fi
        done
    done
    printf '%s' "${out#$'\n'}"
}

# Finish the command line and replace this shell with the server.
llama_exec() {  # EXTRA_ARGS...
    local extra=() v scratch profile dirs=() d bin

    # Extra args from the profile (trusted, but checked like any other)
    if [[ -n "${LLAMA_EXTRA_ARGS:-}" ]]; then
        eval "extra=($LLAMA_EXTRA_ARGS)"
    fi
    extra+=("$@")
    llama_check_args ${extra[@]+"${extra[@]}"}

    # Hardening flags go last so nothing earlier can undo them.
    CMD+=(${extra[@]+"${extra[@]}"}
        --host "$HOST" --port "$PORT"
        --offline --no-ui --no-slots --no-agent --no-ui-mcp-proxy)

    # llama-server reads every option from LLAMA_ARG_* too (LLAMA_ARG_TOOLS,
    # LLAMA_ARG_AGENT, ...). Nothing inherited may configure it.
    # LLAMA_API_KEY is deliberately kept: it only adds authentication.
    for v in $(compgen -e); do
        case "$v" in LLAMA_ARG_*) unset "$v" ;; esac
    done

    echo "Listen:  http://${HOST}:${PORT}"
    if [[ "$HOST" != "127.0.0.1" && "$HOST" != "localhost" && -z "${LLAMA_API_KEY:-}" ]]; then
        echo "WARNING: serving on a non-loopback address with no authentication (set LLAMA_API_KEY to add a key)."
    fi

    if [[ "${LLAMA_SANDBOX:-1}" == "0" ]]; then
        echo "WARNING: LLAMA_SANDBOX=0 -- running WITHOUT the OS sandbox."
        echo "==================="
        exec "${CMD[@]}"
    fi
    if [[ "$(uname -s)" != "Darwin" ]] || ! command -v sandbox-exec >/dev/null 2>&1; then
        llama_die "no sandbox-exec here (macOS only). Refusing to start unsandboxed; LLAMA_SANDBOX=0 overrides."
    fi

    # Private scratch directory, so the server never needs the shared temp dir.
    scratch="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo "${TMPDIR:-/tmp}")"
    scratch="${scratch%/}/llama-server-$PORT"
    mkdir -p "$scratch" && chmod 700 "$scratch"
    scratch=$(cd -P "$scratch" && pwd -P)
    export TMPDIR="$scratch"

    bin=$(llama_realpath "$LLAMA_SERVER")
    CMD[0]="$bin"
    while IFS= read -r d; do dirs+=("$d"); done < <(llama_read_dirs "${READ_FILES[@]}")
    # Extra read-only paths, colon-separated: for a llama.cpp whose libraries
    # live under /Users (a non-default Homebrew prefix), or a --ple table.
    if [[ -n "${LLAMA_SANDBOX_READ:-}" ]]; then
        local more=()
        IFS=: read -r -a more <<< "$LLAMA_SANDBOX_READ"
        for d in ${more[@]+"${more[@]}"}; do
            if [[ -n "$d" ]]; then dirs+=("$(cd -P "$d" && pwd -P)"); fi
        done
    fi
    profile=$(llama_sandbox_profile "$bin" "$PORT" "$scratch" "${dirs[@]}")

    if [[ "${LLAMA_SANDBOX_PRINT:-0}" != "0" ]]; then
        printf '%s\n' "$profile"
        exit 0
    fi
    echo "Sandbox: on (read-only: ${dirs[*]})"
    echo "==================="
    exec sandbox-exec -p "$profile" "${CMD[@]}"
}
