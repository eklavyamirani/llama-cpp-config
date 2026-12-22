#!/usr/bin/env bash
# Qwen4-35B-A3B for a 24 GB Mac (MacBook Air M4): the same launcher, sized down.
# Usage: ./qwen4-35b-a3b-24gb.sh [profile] [extra args...]
#
# Examples:
#   ./qwen4-35b-a3b-24gb.sh                          # coding profile
#   LLAMA_QUANT=UD-IQ2_XS ./qwen4-35b-a3b-24gb.sh    # 2 GB more for other apps
#
# UD-IQ2_M is the largest quant that fits the GPU's share of 24 GB (~17.8 GiB)
# with vision, MTP and a 32K context. Sizes: README.md, "On a 24 GB MacBook Air".
#
# --cache-ram: llama-server keeps up to 8 GB of old prompts in RAM by default,
# a third of this machine. 2 GB still holds one full 32K conversation.
#
# Do NOT add Unsloth's `-ot per_layer_token_embd=CPU`: it turns off llama.cpp's
# automatic fitting, and requests then fail with out-of-memory on 24 GB. The
# n-gram table stays on disk without it (--lazy-mode auto).
#
# Both variables are set for the launcher only. The command line wins over
# them; a conditional (:=) value in local.env does not.

PROFILE="${1:-coding}"
shift 2>/dev/null || true

LLAMA_QUANT="${LLAMA_QUANT:-UD-IQ2_M}" \
LLAMA_CTX_SIZE="${LLAMA_CTX_SIZE:-32768}" \
    exec "$(dirname "${BASH_SOURCE[0]}")/qwen4-35b-a3b.sh" "$PROFILE" --cache-ram 2048 "$@"
