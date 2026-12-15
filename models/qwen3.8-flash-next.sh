#!/usr/bin/env bash
# Qwen3.8-Flash-Next server launcher (sandboxed -- see README.md, "Isolation")
# Usage: ./qwen3.8-flash-next.sh [profile] [extra args...]
# Profiles: coding (default), thinking, instruct
#
# Examples:
#   ./qwen3.8-flash-next.sh                            # coding, loopback only
#   LLAMA_HOST=192.168.64.1 ./qwen3.8-flash-next.sh    # reachable from the VM
#   LLAMA_QUANT=UD-IQ3_XXS ./qwen3.8-flash-next.sh     # larger quant
#
# This is a 125B MoE (6B active) plus a 51B n-gram table. On a 96 GB machine
# only the 2- and 3-bit quants fit: UD-Q4_K_XL is 111 GB. The default,
# UD-Q2_K_XL, is 50.8 GB of weights + a 28.8 GB table. See README.md.

set -euo pipefail

CONFIG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$CONFIG_DIR/lib/launch.sh"

PROFILE="${1:-coding}"
shift 2>/dev/null || true
llama_load_config qwen4 "$PROFILE"
llama_resolve_bind

MODEL_DIR="${LLAMA_MODEL_DIR:-$HOME/.huggingface/Qwen}/Qwen3.8-Flash-Next-GGUF"
QUANT="${LLAMA_QUANT:-UD-Q2_K_XL}"
if ! MODEL=$(llama_first_shard "$MODEL_DIR/$QUANT" "Qwen3.8-Flash-Next-$QUANT"); then
    echo "Error: Qwen3.8-Flash-Next $QUANT not found in $MODEL_DIR/$QUANT"
    echo "Download with:"
    echo "  hf download unsloth/Qwen3.8-Flash-Next-GGUF \\"
    echo "      --include '$QUANT/*' --include 'mmproj-BF16.gguf' \\"
    echo "      --include 'MTP/mtp-Qwen3.8-Flash-Next-Q4_K_M.gguf' \\"
    echo "      --local-dir $MODEL_DIR"
    exit 1
fi

llama_base_cmd
# 1024: this projector prints the same load-time warning as the others
# ("Qwen-VL models require at minimum 1024 image tokens ... on grounding tasks").
llama_add_mmproj "$MODEL_DIR/mmproj-BF16.gguf" 1024

# MTP speculative decoding. Here the head is a separate file and must be passed
# explicitly: llama.cpp does not look in MTP/ by itself. Used only if it was
# downloaded; opt out with LLAMA_MTP=0. The default is the self-contained Q4_K_M
# head (2.8 GB) -- the smaller "shared-" heads borrow tensors from the main
# model, which mainline llama.cpp cannot do.
MTP_MODEL="${LLAMA_MTP_MODEL:-$MODEL_DIR/MTP/mtp-Qwen3.8-Flash-Next-Q4_K_M.gguf}"
MTP_MISSING=0
if [[ "${LLAMA_MTP:-1}" == "0" ]]; then
    MTP_STATUS="off (LLAMA_MTP=0)"
elif [[ -f "$MTP_MODEL" ]]; then
    CMD+=(--model-draft "$MTP_MODEL" --spec-type draft-mtp --spec-draft-n-max 2)
    READ_FILES+=("$MTP_MODEL")
    MTP_STATUS="on ($MTP_MODEL)"
else
    MTP_STATUS="off -- not found: $MTP_MODEL"
    MTP_MISSING=1
fi

echo "=== Qwen3.8-Flash-Next ==="
echo "Profile: $PROFILE"
echo "Quant:   $QUANT"
echo "Model:   $MODEL"
echo "MTP:     $MTP_STATUS"
echo "Binary:  $LLAMA_SERVER"
# Starting without MTP works, just slower, so this is a hint, not an error.
# Only the default head has a known download path.
if [[ "$MTP_MISSING" == "1" && -z "${LLAMA_MTP_MODEL:-}" ]]; then
    echo "         Download with:"
    echo "           hf download unsloth/Qwen3.8-Flash-Next-GGUF \\"
    echo "               --include 'MTP/mtp-Qwen3.8-Flash-Next-Q4_K_M.gguf' \\"
    echo "               --local-dir $MODEL_DIR"
fi

llama_exec "$@"
