# llama-server configuration

Standalone llama.cpp server configs: launcher scripts and sampling profiles
for running local models. **Self-contained** -- nothing here imports from, or
is imported by, the dotfiles repository. It is deployed to
`~/.config/llama-server` and is intended to move to its own remote, at which
point it can be cloned by `~/.config/external-repos.json` the way the Neovim
config already is.

Only machines that actually *serve* a model need this. Clients (for example a
VM talking to a host over HTTP) need nothing from here -- they only need a
`baseUrl`, which lives in the pi agent's `models.json` in dotfiles.

The current model is **Qwen3.8-27B**. `qwen3.6-27b.sh` and the top-level
`profiles/*.env` it reads are the previous generation, kept only so an
existing 3.6 download keeps working.

## Quick Start

```bash
# Qwen3.8-27B for coding (default), loopback only
~/.config/llama-server/models/qwen3.8-27b.sh

# Thinking profile
~/.config/llama-server/models/qwen3.8-27b.sh thinking

# Override context size
~/.config/llama-server/models/qwen3.8-27b.sh coding --ctx-size 131072

# Override port
LLAMA_PORT=9000 ~/.config/llama-server/models/qwen3.8-27b.sh

# Serve a VM on the host-only bridge (see "Serving a VM client")
LLAMA_HOST=192.168.64.1 ~/.config/llama-server/models/qwen3.8-27b.sh coding
```

## Structure

```
profiles/       Reusable parameter presets
  coding.env    Qwen3.6: precise coding (temp=0.6, no presence penalty)
  thinking.env  Qwen3.6: general reasoning (temp=1.0, presence penalty=1.5)
  instruct.env  Qwen3.6: non-thinking mode (temp=0.7)
  qwen3.8/      Qwen3.8 sampling sets (different from 3.6 -- see below)
    coding.env
    thinking.env
    instruct.env
models/         Per-model launcher scripts
  qwen3.6-27b.sh
  qwen3.8-27b.sh
```

## Requirements

`llama-server` on `PATH`. On Apple Silicon, Homebrew's build is Metal-enabled
and ships `llama-server`:

```bash
brew install llama.cpp
```

`ggml` only disables Metal on Intel Macs. Build from source when you need
Metal kernels newer than Homebrew's pinned release. Note that on a Homebrew
prefix other than `/opt/homebrew`, the `ggml` and `openssl@3` bottles are not
relocatable and compile from source regardless.

The scripts find the binary via `which llama-server`, falling back to
`~/repositories/llama.cpp/build/bin/llama-server`, or set `LLAMA_SERVER`.

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `LLAMA_SERVER` | auto-detect | Path to llama-server binary |
| `LLAMA_HOST` | `127.0.0.1` | Bind address (3.8 script only) |
| `LLAMA_PORT` | 8001 | Server port |
| `LLAMA_CTX_SIZE` | 65536 | Context window size |
| `LLAMA_QUANT` | `UD-Q4_K_XL` | Quant to load (3.8 script only) |
| `LLAMA_MTP` | 1 | Set to 0 to disable MTP speculative decoding |
| `LLAMA_MODEL_DIR` | `~/.huggingface/Qwen` | Where the GGUFs live (3.8 script only) |
| `LLAMA_KV_Q8` | 0 | Set to 1 for a q8_0 KV cache (slower here; see below) |
| `LLAMA_IMAGE_MIN_TOKENS` | 1024 | Minimum image tokens; Qwen-VL needs this for grounding |

### Setting them once: `local.env`

Every variable above can be set permanently in an untracked
`local.env` beside this README, so a serving machine does not retype its bind
address on every launch:

```bash
cp ~/.config/llama-server/local.env.example ~/.config/llama-server/local.env
# then edit; it already sets LLAMA_HOST=192.168.64.1
LLAMA_HOST=192.168.64.1 ~/.config/llama-server/models/qwen3.8-27b.sh coding
# becomes just:
~/.config/llama-server/models/qwen3.8-27b.sh coding
```

Precedence, verified in all three cases:

| Situation | Bind address used |
|-----------|-------------------|
| `local.env` sets it, no env var | value from `local.env` |
| env var on the command line | **the command line wins** |
| no `local.env` at all | `127.0.0.1` (the safe default) |

That ordering is why the file must use conditional assignment
(`: "${LLAMA_HOST:=192.168.64.1}"`) rather than a plain `export` -- a plain
assignment would clobber a deliberate one-off override.

`local.env` is gitignored on purpose. Which address a machine serves on, and
where its models live, are facts about that machine rather than about this
configuration, and only a machine that actually serves a model needs them at
all. It is sourced after the sampling profile, so it can override profile
values too.

### Two flags the server's own startup log asks for

Both are passed by the launcher:

- `--no-reasoning-preserve`. The chat template replays previous turns'
  reasoning back into context by default. That inflates the prompt on every
  turn, which is expensive here because prompt processing is the bottleneck
  (~138 tok/s) rather than generation (~16 tok/s). Qwen's own guidance is to
  strip prior thinking from history, so this is cheaper *and* more correct.
- `--image-min-tokens 1024`. Qwen-VL warns at load that grounding tasks need
  at least this many image tokens. Without it, grounding is quietly inaccurate
  rather than failing loudly.

### On `-np` (slot count)

Left at the server default deliberately. `-np 1` was measured and reverted: it
freed about 2 GB of KV cache on a 96 GB machine and changed throughput not at
all (identical either way, prompt processing within run-to-run noise), while
collapsing prefix caching to a single conversation. The server picks a slot by
longest-common-prefix similarity, so with one slot two concurrent sessions
evict each other and both pay full prompt reprocessing.

One 65536-token KV cache costs roughly 0.7 GB on this model, so context is
cheap; raising `LLAMA_CTX_SIZE` is limited by how long you will wait to fill
the window (~138 tok/s cold), not by memory.

## Models

Stored in `~/.huggingface/Qwen`, separate from this config. Override with
`LLAMA_MODEL_DIR`.

```bash
hf download unsloth/Qwen3.8-27B-GGUF \
    --include "*UD-Q4_K_XL*" --include "*mmproj-BF16*" --include "MTP/*" \
    --local-dir ~/.huggingface/Qwen
```

That is ~20 GB: 17.6 GB weights, a 0.9 GB vision projector, and the 1.4 GB MTP
draft model.

### Quant choice on a 96 GB M3 Max

`UD-Q4_K_XL` is the default because it is fastest to decode. All of these fit;
set `LLAMA_QUANT` to switch. Generation is bandwidth-bound, so the size column
is roughly inversely proportional to tokens/sec.

| Quant | Size | Notes |
|-------|------|-------|
| `UD-Q4_K_XL` | 17.6 GB | Default. Best tokens/sec. |
| `UD-Q5_K_XL` | 20.9 GB | |
| `UD-Q6_K_XL` | 25.3 GB | Noticeably better on code, still comfortable. |
| `UD-Q8_K_XL` | 31.5 GB | Near-lossless; slowest of the four. |

### MTP (speculative decoding)

Unlike Qwen3.6, where the MTP head was baked into the main GGUF, Qwen3.8 ships
it as a **separate draft model** under `MTP/`. The launcher passes it as
`--model-draft ... --spec-type draft-mtp --spec-draft-n-max 2`. Enabled by
default, costs 1-2 GB, skipped automatically if the `MTP/` file is absent. Set
`LLAMA_MTP=0` to disable.

### KV cache

Left at f16. Measured on the M3 Max, the `q8_0` cache inherited from the
Qwen3.6 script cost about 30% of generation throughput (7.1 vs 9.3 tok/s,
measured in Low Power mode; the ratio is what matters) to
save memory that machine has to spare. Set `LLAMA_KV_Q8=1` only when context
size is genuinely memory-constrained.

## Serving a VM client

A VM on the host-only bridge reaches the host at `192.168.64.1`. The server has
**no authentication**, so it binds loopback unless told otherwise:

```bash
LLAMA_HOST=192.168.64.1 ~/.config/llama-server/models/qwen3.8-27b.sh coding
```

Bind to `192.168.64.1` rather than `0.0.0.0`: that exposes the server on the VM
bridge only, not on Wi-Fi/Ethernet. The script warns on any non-loopback bind.

The client side (pi provider, aliases) is configured in the dotfiles
repository and needs nothing from this directory.

## Parameter Reference (Qwen3.8)

Source: https://unsloth.ai/docs/models/qwen3.8

| Use Case | temp | top_p | top_k | presence_penalty |
|----------|------|-------|-------|-----------------|
| Thinking / coding | 1.0 | 0.95 | 20 | 0.0 |
| Instruct (non-thinking) | 0.7 | 0.80 | 20 | 1.5 |

Qwen3.8 publishes only these two sampling sets, so the `coding` profile uses
the thinking values verbatim. Two differences from Qwen3.6 worth noting: 3.6's
coding profile lowered temp to 0.6, and 3.6's thinking profile used
`presence_penalty=1.5` where 3.8 wants `0.0`.

Native context is 262144 tokens (extendable to 1M via YaRN); the launcher
defaults to 65536. That default is about fill time, not memory -- a 65536-token
KV cache costs only ~0.7 GB here, so the constraint is how long you will wait
to process a cold window at ~138 tok/s. Keep `contextWindow` in any client
config consistent with whatever `--ctx-size` actually runs.

## Performance notes (measured, M3 Max + Metal)

### Set macOS to High Power. It is worth ~40% of throughput.

This is the single largest performance factor found, larger than any flag in
this repository. Same machine, same build, same prompts, three samples each:

| macOS power mode | Generation | Prompt processing |
|------------------|-----------|-------------------|
| Low Power | 9.2-9.5 tok/s | 105 tok/s |
| **High Power** | **15.4-15.9 tok/s** | **138 tok/s** |

Settings > Battery > Energy Mode, on mains power. Low Power throttles the GPU
and llama.cpp reports nothing unusual -- it simply runs slower, which is easily
misread as a llama.cpp or model problem. It was misread that way here for some
time, and produced a wrong diagnosis (see below).

Roughly 300 GB/s of memory bandwidth divided by 16.34 GiB of weights caps
generation near 18 tok/s, so **15.7 tok/s is about 87% of theoretical** -- close
to optimal for a 27B Q4 on this hardware, not a problem needing a fix.

If the machine is on battery, or you want it quiet, ~9.3 tok/s is the cost of
that. A legitimate trade, but worth choosing rather than discovering.

### Backend

`llama-bench -p 512 -n 64`, Homebrew llama.cpp `b10809`, Qwen3.8-27B
`UD-Q4_K_XL`. NOTE: these three rows were taken in Low Power mode, so the
absolute numbers are low; the ratios between them still hold.

| Config | pp512 | tg64 |
|--------|-------|------|
| `-ngl 99` (default) | 108 t/s | 7.9 t/s |
| `-ngl 0` (CPU only) | 15 t/s | 4.1 t/s |
| `-fa 1` | 105 t/s | 7.8 t/s |

- **Metal works.** Offload is a 7.3x speedup on prompt processing. A loaded
  `MTL` backend line in the startup log is not by itself proof of that; the
  `-ngl 0` comparison is.
- **Flash attention changes nothing here** -- it is already engaged.
- **MTP earns its keep**: 199/199 draft tokens accepted on predictable output,
  so interactive use feels faster than `tg64` suggests.
- **A source build of llama.cpp is not indicated.** An earlier reading of the
  Low Power numbers blamed immature Metal kernels for this architecture
  (llama.cpp calls it `qwen35`) and recommended building master. With the power
  mode corrected, throughput is near the bandwidth ceiling and Homebrew's build
  is fine. Check the power mode before suspecting the toolchain.

### Verified working

- `--no-reasoning-preserve`: 420 tokens of prior-turn reasoning added **0**
  tokens to the next prompt. Confirmed stripped.
- Prefix caching: a repeated prefix reused 1099 of 1615 tokens, cutting prompt
  time from ~15s to ~5s. The server selects a slot by longest-common-prefix
  similarity (visible in the log as `selected slot by LCP similarity`).
- Vision: reads text and counts shapes correctly from a screenshot, ~11s for a
  ~1100-token image prompt. It also correctly reported "zero circles" for an
  image whose own caption claimed three were present but which were cropped
  out of frame -- it describes what is there, not what the text suggests.

## Parameter Reference (Qwen3.6, legacy)

Source: https://unsloth.ai/docs/models/qwen3.6

| Use Case | temp | top_p | presence_penalty |
|----------|------|-------|-----------------|
| Coding (thinking) | 0.6 | 0.95 | 0.0 |
| General (thinking) | 1.0 | 0.95 | 1.5 |
| Instruct (non-thinking) | 0.7 | 0.8 | 1.5 |
