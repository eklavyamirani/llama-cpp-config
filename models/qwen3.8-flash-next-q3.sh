#!/usr/bin/env bash
# Qwen3.8-Flash-Next at UD-Q3_K_XL: the same launcher, a larger quant.
# Usage: ./qwen3.8-flash-next-q3.sh [profile] [extra args...]
#
# Needs ~70 GB free for the GPU weights, MTP head, KV and compute buffers (60.7
# GB of weights; the 28.8 GB n-gram table is paged in from disk as rows are
# read). On the 128 GB M1 Ultra that means only with the 35 GB VM shut down --
# with both VMs up, use qwen3.8-flash-next.sh (UD-Q2_K_XL). See README.md.
#
# LLAMA_QUANT is set for the launcher only, not exported: an explicit
# LLAMA_QUANT on the command line still wins.

LLAMA_QUANT="${LLAMA_QUANT:-UD-Q3_K_XL}" \
    exec "$(dirname "${BASH_SOURCE[0]}")/qwen3.8-flash-next.sh" "$@"
