#!/usr/bin/env bash
# Checks, on this Mac, that the sandbox the launchers apply denies what it
# claims to. It runs ordinary system tools (ls, cat, touch, sh, nc) under the
# exact profile lib/launch.sh generates, with a throwaway directory in $HOME
# standing in for the model directory. Takes a few seconds, loads no model.
#
#   ~/.config/llama-server/tools/sandbox-selftest.sh
#
# It cannot tell you whether Metal still works inside the sandbox -- only a
# real launch does (look for the MTL backend line and the usual tok/s).

set -uo pipefail

CONFIG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$CONFIG_DIR/lib/launch.sh"

[[ "$(uname -s)" == "Darwin" ]] || llama_die "macOS only"
PORT=18001   # not the serving port, so this can run beside a live server

ALLOWED=$(mktemp -d "$HOME/.llama-selftest-allowed.XXXXXX")
PRIVATE=$(mktemp -d "$HOME/.llama-selftest-private.XXXXXX")
SCRATCH=$(mktemp -d "$(getconf DARWIN_USER_TEMP_DIR)llama-selftest.XXXXXX")
ALLOWED=$(cd -P "$ALLOWED" && pwd -P); SCRATCH=$(cd -P "$SCRATCH" && pwd -P)
echo data > "$ALLOWED/file"; echo secret > "$PRIVATE/file"
trap 'rm -rf "$ALLOWED" "$PRIVATE" "$SCRATCH"' EXIT

fail=0
report() {  # WANT GOT WHAT
    if [[ "$1" == "$2" ]]; then echo "  ok    $3 -> $2"
    else echo "  FAIL  $3 -> $2 (expected $1)"; fail=1; fi
}
sandboxed() {  # BIN ARGS... ; the profile only lets BIN itself be executed
    local bin; bin=$(llama_realpath "$1"); shift
    sandbox-exec -p "$(llama_sandbox_profile "$bin" "$PORT" "$SCRATCH" "$ALLOWED")" "$bin" "$@"
}
probe() {  # WANT WHAT BIN ARGS...
    local want="$1" what="$2"; shift 2
    if sandboxed "$@" >/dev/null 2>&1; then report "$want" allow "$what"
    else report "$want" deny "$what"; fi
}
listens() {  # WANT PORT WHAT ; can something outside connect to nc inside?
    sandboxed /usr/bin/nc -l 127.0.0.1 "$2" >/dev/null 2>&1 &
    local pid=$! got=deny
    sleep 1
    if /usr/bin/nc -z -w 2 127.0.0.1 "$2" >/dev/null 2>&1; then got=allow; fi
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    report "$1" "$got" "$3"
}

# If the profile does not even compile, every "deny" below would pass for the
# wrong reason. Show the error and stop.
if ! sandboxed /usr/bin/true; then
    llama_die "the profile was rejected by sandbox-exec (message above). Nothing was tested."
fi

echo "Must be denied:"
probe deny  "list the home directory"            /bin/ls "$HOME"
probe deny  "read a file elsewhere in home"      /bin/cat "$PRIVATE/file"
probe deny  "write to the home directory"        /usr/bin/touch "$HOME/.llama-selftest-probe"
probe deny  "write to the model directory"       /usr/bin/touch "$ALLOWED/new"
probe deny  "run another program"                /bin/sh -c "/bin/ls /"
listens deny $((PORT + 1))  "listen on another port"
if /usr/bin/nc -z -w 3 1.1.1.1 443 >/dev/null 2>&1; then
    probe deny "connect out to the internet"     /usr/bin/nc -z -w 3 1.1.1.1 443
else
    echo "  skip  connect out to the internet (this Mac is offline, cannot tell)"
fi
rm -f "$HOME/.llama-selftest-probe"

echo "Must still work:"
probe allow "read the model directory"           /bin/cat "$ALLOWED/file"
probe allow "write to the scratch directory"     /usr/bin/touch "$SCRATCH/new"
listens allow "$PORT" "accept a connection on the serving port"

if (( fail )); then echo "FAILED -- do not rely on the sandbox until this passes."; exit 1; fi
echo "All checks passed."
