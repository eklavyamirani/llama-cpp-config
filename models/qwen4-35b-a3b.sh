#!/usr/bin/env bash
# Qwen4-35B-A3B server launcher (sandboxed -- see README.md, "Isolation")
# Usage: ./qwen4-35b-a3b.sh [profile] [extra args...]
# Profiles: coding (default), thinking, instruct
#
# Examples:
#   ./qwen4-35b-a3b.sh                            # coding profile, loopback only
#   LLAMA_CTX_SIZE=1048576 ./qwen4-35b-a3b.sh     # the model's native maximum
#   LLAMA_HOST=192.168.64.1 ./qwen4-35b-a3b.sh    # reachable from the local VM
#   LLAMA_QUANT=UD-Q4_K_XL ./qwen4-35b-a3b.sh     # smaller quant
#
# 35B MoE with 3B active per token, plus a 20B n-gram embedding table that
# every quant ships as its own second file. UD-Q6_K_XL is 30.5 GB of weights
# + a 21.8 GB table. Why Q6 and not Q4: README.md, "Qwen4-35B-A3B".

set -euo pipefail

CONFIG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$CONFIG_DIR/lib/launch.sh"

PROFILE="${1:-coding}"
shift 2>/dev/null || true
llama_load_config qwen4 "$PROFILE"
llama_resolve_bind

# Its own subdirectory: every Qwen GGUF repo names its projector
# mmproj-BF16.gguf, so sharing ~/.huggingface/Qwen with the 27B would clobber.
MODEL_DIR="${LLAMA_MODEL_DIR:-$HOME/.huggingface/Qwen}/Qwen4-35B-A3B-GGUF"
QUANT="${LLAMA_QUANT:-UD-Q6_K_XL}"
if ! MODEL=$(llama_first_shard "$MODEL_DIR/$QUANT" "Qwen4-35B-A3B-$QUANT"); then
    echo "Error: Qwen4-35B-A3B $QUANT not found in $MODEL_DIR/$QUANT"
    echo "Download with:"
    echo "  hf download unsloth/Qwen4-35B-A3B-GGUF \\"
    echo "      --include '$QUANT/*' --include 'mmproj-BF16.gguf' \\"
    echo "      --local-dir $MODEL_DIR"
    exit 1
fi

# 262144, not the 65536 the other launchers use: agent sessions here reached
# 48K within minutes. Not the native 1M either -- see README.md for why.
DEFAULT_CTX_SIZE=262144
llama_base_cmd
# 1024: this projector prints the same load-time warning as the 27B's
# ("Qwen-VL models require at minimum 1024 image tokens ... on grounding tasks").
llama_add_mmproj "$MODEL_DIR/mmproj-BF16.gguf" 1024

# MTP speculative decoding. Unlike Qwen3.8-27B, the MTP layer is built into
# every quant of this repo, so there is no --model-draft and nothing extra to
# download. Opt out with LLAMA_MTP=0.
if [[ "${LLAMA_MTP:-1}" != "0" ]]; then
    CMD+=(--spec-type draft-mtp --spec-draft-n-max 2)
    MTP_STATUS="on (built into the model)"
else
    MTP_STATUS="off (LLAMA_MTP=0)"
fi

echo "=== Qwen4-35B-A3B ==="
echo "Profile: $PROFILE"
echo "Quant:   $QUANT"
echo "Model:   $MODEL"
echo "MTP:     $MTP_STATUS"
echo "Binary:  $LLAMA_SERVER"

llama_exec "$@"
