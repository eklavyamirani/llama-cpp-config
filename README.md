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

Two Qwen4-architecture models are also configured: **Qwen4-35B-A3B** and
**Qwen3.8-Flash-Next**. Their launchers are sandboxed -- see
[Isolation](#isolation-qwen4-35b-a3b-qwen38-flash-next). Both have been run
on the M3 Max through their launchers, and both have measured figures below.
Where those sections cite sizes or architecture, that comes from the model
cards and the llama.cpp source.

## Quick Start

Clone into `~/repositories`, then link it to `~/.config/llama-server`, the path
every command in this README uses (note that it differs from the repo name):

```bash
git clone https://github.com/eklavyamirani/llama-cpp-config.git ~/repositories/llama-cpp-config
mkdir -p ~/.config
ln -sn ~/repositories/llama-cpp-config ~/.config/llama-server
```

`~/.config/llama-server` must not exist beforehand: if it is a real directory,
`ln` creates the link *inside* it. Move an old copy aside first, and carry over
its `local.env` if it has one.

Then run a model:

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

# Qwen4-35B-A3B / Qwen3.8-Flash-Next, sandboxed; same profiles and variables
~/.config/llama-server/models/qwen4-35b-a3b.sh
~/.config/llama-server/models/qwen3.8-flash-next.sh thinking

# On a 24 GB MacBook Air
~/.config/llama-server/models/qwen4-35b-a3b-24gb.sh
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
  qwen4/        Qwen4-architecture sampling sets (35B-A3B and Flash-Next)
    coding.env
    thinking.env
    instruct.env
models/         Per-model launcher scripts
  qwen3.6-27b.sh
  qwen3.8-27b.sh
  qwen4-35b-a3b.sh        sandboxed
  qwen4-35b-a3b-24gb.sh   the same sized for a 24 GB Mac (MacBook Air M4)
  qwen3.8-flash-next.sh   sandboxed
  qwen3.8-flash-next-q3.sh  the same at UD-Q3_K_XL, for when memory allows
lib/
  launch.sh     Shared by the sandboxed launchers: flag checks, sandbox profile
tools/
  sandbox-selftest.sh     Proves on this Mac that the sandbox denies what it should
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

The Qwen4-architecture models need llama.cpp **v1.1.1 or newer**: both GGUFs
declare `general.architecture = qwen4exp`, and Qwen4-35B-A3B support landed in
`model: qwen4` (ggml-org/llama.cpp#33626), which is in the v1.1.1 tag.
Homebrew's stable formula is v1.1.1 (checked 2026-12-13), so
`brew upgrade llama.cpp` is enough. Several `qwen4exp` fixes are on master
only -- fused QKV (#33853) and two MTP changes (#33702, #33778) -- so if
output or draft acceptance looks wrong, that is the first thing to rule out.

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `LLAMA_SERVER` | auto-detect | Path to llama-server binary |
| `LLAMA_HOST` | `127.0.0.1` | Bind address (not the 3.6 script) |
| `LLAMA_PORT` | 8001 | Server port |
| `LLAMA_CTX_SIZE` | 65536 | Context window size. Default is 262144 for Qwen4-35B-A3B, 32768 for its 24 GB launcher |
| `LLAMA_QUANT` | per model | Quant to load (not the 3.6 script). `UD-Q4_K_XL` for the 27B, `UD-Q6_K_XL` for Qwen4-35B-A3B (`UD-IQ2_M` for its 24 GB launcher), `UD-Q2_K_XL` for Flash-Next |
| `LLAMA_MTP` | 1 | Set to 0 to disable MTP speculative decoding |
| `LLAMA_MODEL_DIR` | `~/.huggingface/Qwen` | Where the GGUFs live (not the 3.6 script). The Qwen4-architecture models each use a subdirectory of it |
| `LLAMA_KV_Q8` | 0 | Set to 1 for a q8_0 KV cache (slower here; see below) |
| `LLAMA_IMAGE_MIN_TOKENS` | 1024 | Minimum image tokens; Qwen-VL needs this for grounding. Every launcher's projector asks for 1024 at load |

Sandboxed launchers only:

| Variable | Default | Description |
|----------|---------|-------------|
| `LLAMA_SANDBOX` | 1 | Set to 0 to run without the macOS sandbox (prints a warning) |
| `LLAMA_SANDBOX_READ` | unset | Extra read-only directories, colon-separated |
| `LLAMA_SANDBOX_PRINT` | 0 | Set to 1 to print the sandbox profile and exit |
| `LLAMA_API_KEY` | unset | llama-server's own variable for `--api-key`; passed through |
| `LLAMA_REASONING_PRESERVE` | 1 | Set to 0 to pass `--no-reasoning-preserve` |
| `LLAMA_MTP_MODEL` | see script | Flash-Next only: path of the MTP head |

`--host` and `--port` are refused as extra arguments there; use `LLAMA_HOST`
and `LLAMA_PORT`.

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

### Qwen4-35B-A3B

35B MoE with 3B active per token, plus a 20B n-gram embedding table that every
quant ships as its own second file. Native context 1,048,576. Apache-2.0.
It gets its own subdirectory because every Qwen GGUF repo names its projector
`mmproj-BF16.gguf`.

```bash
hf download unsloth/Qwen4-35B-A3B-GGUF \
    --include "UD-Q6_K_XL/*" --include "mmproj-BF16.gguf" \
    --local-dir ~/.huggingface/Qwen/Qwen4-35B-A3B-GGUF
```

| Quant | Weights + table | Mean KLD | Notes |
|-------|-----------------|----------|-------|
| `UD-Q4_K_XL` | 24.7 + 11.5 GB | 0.0375 | |
| `UD-Q5_K_XL` | 27.8 + 15.4 GB | 0.0278 | |
| `UD-Q6_K_XL` | 30.5 + 21.8 GB | 0.0247 | Default |
| `UD-Q8_K_XL` | 40.5 + 21.8 GB | 0.0171 | |

The default is `UD-Q6_K_XL`, unlike the 27B's Q4, because the reason for Q4
there carries little weight here: only 3B parameters are read per token, and
Q6 still generates 55-74 tok/s (below). What Q6 buys is less clear-cut. Unsloth's
figures (KLD above, from https://unsloth.ai/docs/models/qwen4) show
divergence from the original a third lower than Q4, and Q6 bundles the Q8_0
n-gram table instead of IQ4_NL; but their task accuracy is flat from Q4 to Q8
(95.0 / 94.9 / 94.8%, BF16 95.3%), tool calling included. So this is a bet
that lower divergence matters over long agent runs, at a speed cost that has
not been isolated: Q4 was never timed in High Power mode.

- **MTP is built into every quant**, so the launcher passes only
  `--spec-type draft-mtp --spec-draft-n-max 2`, no `--model-draft`.
  `LLAMA_MTP=0` disables it.
- **The table is a lookup, not a matmul.** llama.cpp registers
  `per_layer_token_embd` as an input-layer `GET_ROWS` tensor, like
  `token_embd`, so a token reads a few rows of it rather than all of it. The
  measurements below bear that out: a 36 GB download runs ~3x faster than the
  17.6 GB dense 27B, because only 3B parameters are active per token.

**Context defaults to 262144**, four times the other launchers, because agent
sessions reached 48K tokens within minutes. It is not set to the native 1M:

- The KV cache is allocated for the whole window at load. From the GGUF
  header (10 attention layers, 2 KV heads of 256) that is roughly 24 KB a
  token: about 6 GB at 262144 and about 25 GB at 1M, next to a 52 GB model on
  a machine that also hosts the VM. An estimate -- the load log prints the
  real figure.
- Losing a slot means reprocessing it. At ~650 tok/s a full 262144 window
  takes about 7 minutes; a full 1M window takes about 27.
- Unsloth's long-context check stops at 128K.

`LLAMA_CTX_SIZE=1048576` is there when a task needs it. Keep the client's
`contextWindow` equal to whatever is running.

Measured on the M3 Max, `coding` profile, MTP on, real agent traffic from the
VM rather than a benchmark:

| | `UD-Q6_K_XL`, High Power | `UD-Q4_K_XL`, power mode not recorded | Qwen3.8-27B Q4, High Power |
|---|---|---|---|
| Prompt processing, prompts over ~2000 tokens | 605-685 tok/s | 330-430 tok/s | 138 tok/s |
| Generation | 55-74 tok/s, median 63 | 37-55 tok/s | 15-16 tok/s |
| MTP draft acceptance per request | 0.62-0.89, median 0.76 | 0.55-1.0, median 0.75 | |

**The two Qwen4 columns do not compare quants.** A larger quant cannot be
faster, so the Q4 run was evidently in a lower power state; the gap is the
power-mode effect described in the performance notes, not Q6 against Q4.

Short prompts report far lower prompt-processing rates (around 100-200 tok/s
for 20-50 tokens); that is fixed per-request overhead, not a slowdown. A cold
45,937-token prompt took 72 s on Q6.
- **Reasoning is preserved across turns.** The 27B launcher passes
  `--no-reasoning-preserve`; these do not, because the Qwen4-architecture
  cards keep `preserve_thinking` on by default and credit it with better KV
  cache reuse. That is the opposite trade from the 27B section above and has
  not been measured here; `LLAMA_REASONING_PRESERVE=0` switches it.

#### On a 24 GB MacBook Air (M4)

`qwen4-35b-a3b-24gb.sh` is the launcher above with `UD-IQ2_M`, a 32768 context
and a 2 GB prompt cache. **Not yet run on an Air**; what follows is computed or
quoted, as marked.

```bash
hf download unsloth/Qwen4-35B-A3B-GGUF \
    --include "UD-IQ2_M/*" --include "mmproj-BF16.gguf" \
    --local-dir ~/.huggingface/Qwen/Qwen4-35B-A3B-GGUF
```

The limit is not 24 GB but Metal's working set, reported as
[17.76 GiB on a 24 GB M4 Pro](https://www.kartit.net/blog/qwen38-27b-24gb-macbook/).
llama.cpp leaves 1 GiB of that free, so ~16.8 GiB is usable. The 11.5 GB n-gram
table does not count: it is read from disk.

| Quant | Download | GPU memory, text only | With vision | Mean KLD | Fully on GPU |
|-------|----------|-----------|-------------|----------|--------------|
| `UD-IQ2_XS` | 24.5 GB | 13.6 GiB | 14.4 GiB | 0.162 | Yes, with ~2 GB more for other apps |
| `UD-IQ2_M` | 26.6 GB | 15.6 GiB | 16.4 GiB | 0.108 | **Default** |
| `UD-Q2_K_XL` | 27.7 GB | 16.6 GiB | 17.4 GiB | 0.093 | Only without the projector |
| `UD-IQ3_XXS` | 28.7 GB | 17.5 GiB | 18.4 GiB | 0.076 | No |
| `UD-IQ4_XS` | 32.0 GB | 20.6 GiB | 21.5 GiB | 0.053 | No |

GPU memory is weights + KV + MTP + compute buffers at 32768 context, from
llama.cpp v1.2.0's own allocations on a CPU build, so Metal's compute buffers
may differ a little. The startup log has the real figures; the limit is its
`recommendedMaxWorkingSetSize` line. A quant that does not fit still starts:
llama.cpp moves part of it to the CPU, which is slower.

- **Why not `UD-IQ4_XS`**, which Unsloth suggests for 24 GB: on a
  [24 GB M5 Pro Mac mini](https://halfpennymac.com/qwen4-35b-a3b-24gb-mac-mini-benchmark)
  it ran, but reached 8.5 GB of swap during a compile, on a headless machine.
  The cost of 2-bit is real but small in Unsloth's tests: 94.3% task accuracy
  against 95.2%, and tool calling within noise of Q8.
- **Why 32768 context**: 65536 adds ~1 GiB, which no longer fits with vision,
  and a cold window takes minutes to process on this chip. Set the client's
  `contextWindow` to match.
- **Expect roughly 25 tok/s** generation and 150-200 tok/s prompt processing.
  An estimate, scaled from the M3 Max by memory bandwidth (120 vs ~300 GB/s) and
  GPU cores. The Air has no fan, so long runs will slow down further.
- **Do not raise `iogpu.wired_limit_mb`** to fit a bigger quant. The M4 Pro above
  kernel-panicked when overfilled, and again after raising it.
- **Skip Qwen3.8-27B here.** That M4 Pro managed 12.6 tok/s at `UD-Q3_K_XL`; the
  Air has less than half its bandwidth.

### Qwen3.8-Flash-Next

125B MoE with 6B active, plus a 51B n-gram table: the August 2026 preview of
the Qwen4 architecture. Native context 262,144. License is
`qwen-community-1.0`, not Apache.

**Runs on the M3 Max (2026-12-15)** through `qwen3.8-flash-next.sh` and
works well in use. One agent session from the VM, `UD-Q2_K_XL`, default
65536 context, power mode not recorded, **no MTP** (the log has no
`draft acceptance` line, so speculation was not running):

| | Qwen3.8-Flash-Next `UD-Q2_K_XL`, no MTP | Qwen4-35B-A3B `UD-Q6_K_XL` + MTP, High Power |
|---|---|---|
| Prompt processing, prompts over ~2000 tokens | 350-377 tok/s | 605-685 tok/s |
| Largest prompt | 6,771 tokens in 17.1 s | 45,937 tokens in 72 s (cold) |
| Generation | 30-33 tok/s, median 31 | 55-74 tok/s, median 63 |

Generation eased from ~33 to ~30-31 tok/s as the session grew from 2K to 28K
tokens. Prompts under ~200 tokens report 100-210 tok/s, the same fixed
per-request overhead as on the 35B. The columns are not a like-for-like
comparison: the power mode differs or is unknown, and only the 35B had MTP.
The projector loaded, and printed the 1024-image-token grounding warning, so
the launcher now passes `--image-min-tokens 1024` as the others do.

**On 96 GB this only runs at 2-3 bits.** `UD-Q4_K_XL` is 111 GB.

```bash
hf download unsloth/Qwen3.8-Flash-Next-GGUF \
    --include "UD-Q2_K_XL/*" --include "mmproj-BF16.gguf" \
    --local-dir ~/.huggingface/Qwen/Qwen3.8-Flash-Next-GGUF
```

| Quant | Weights + table | Total | On 96 GB |
|-------|-----------------|-------|----------|
| `UD-IQ2_XS` | 47.0 + 28.8 GB | 75.8 GB | Fits |
| `UD-Q2_K_XL` | 50.8 + 28.8 GB | 79.6 GB | Default: fits even with the table fully resident |
| `UD-IQ3_XXS` | 54.8 + 28.8 GB | 83.6 GB | Tight |
| `UD-Q3_K_XL` | 60.7 + 28.8 GB | 89.5 GB | Only if most of the table stays on disk |
| `UD-Q4_K_XL` | 82.5 + 28.8 GB | 111.3 GB | Does not fit |

Whether a 125B model at ~2.5 bits beats Qwen4-35B-A3B at 6-8 bits on the same
machine is an open question, and the reason both are configured. The default
quant is a guess that errs toward fitting, not a measured optimum.

**On a 128 GB machine that also hosts VMs**, count what is left after them,
not the total. Only the GPU weights, MTP head, KV and compute buffers must stay
resident; the n-gram table is memory-mapped and paged in by row. Against
128 GB with 20 + 35 GB of VMs (~65 GB left after macOS, an estimate):

| Quant | Resident (estimated) | Fits beside both VMs |
|-------|----------------------|----------------------|
| `UD-Q2_K_XL` | ~57-59 GB | Yes: `qwen3.8-flash-next.sh` |
| `UD-IQ3_XXS` | ~61-63 GB | Tight |
| `UD-Q3_K_XL` | ~67-69 GB | No: `qwen3.8-flash-next-q3.sh`, with the 35 GB VM shut down |

The estimates are not measured; the load log's `Metal_Mapped model buffer
size`, `KV buffer size` and `compute buffer size` lines give the real figures.
Over budget, the server still starts: macOS compresses or swaps the VMs to make
room and table lookups go to disk, so everything slows instead of failing.

MTP is a separate file here and is used only if present:

```bash
hf download unsloth/Qwen3.8-Flash-Next-GGUF \
    --include "MTP/mtp-Qwen3.8-Flash-Next-Q4_K_M.gguf" \
    --local-dir ~/.huggingface/Qwen/Qwen3.8-Flash-Next-GGUF
```

Use that self-contained head (2.8 GB), not the smaller `shared-` ones: those
borrow tensors from the main model, which mainline llama.cpp has no code for.
Unsloth's `MTP/README.md` says stock llama.cpp cannot use these heads at all;
v1.1.1 does have an MTP block in `src/models/qwen4exp.cpp`, so that may be
out of date. Confirm in the log: `draft acceptance = ...` appears only when
speculation is actually running.

Every launcher prints an `MTP:` line at startup -- `on`, `off (LLAMA_MTP=0)`,
or `off -- not found` followed by the download command for the missing head.
A missing head is not an error: the server starts without speculation. That is
how the measured run above ended up without MTP.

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

## Isolation (Qwen4-35B-A3B, Qwen3.8-Flash-Next)

A GGUF is data. A model reaches the host only through what `llama-server` does
on its behalf, so the server is what gets confined. Tool calls a model emits
are executed by the *client* (the agent in the VM), never on the host, unless
server-side tools are switched on.

> **Verified on the Mac (2026-12-13), for Qwen4-35B-A3B.**
> `tools/sandbox-selftest.sh` passes all ten checks, and a sandboxed launch
> loads the model, serves the VM and runs at full speed: prompt processing
> 350-430 tok/s sandboxed against 330-390 without, generation 38-54 against
> 37-55. No measurable cost, so Metal is working inside the sandbox.
> Flash-Next has since been launched through its launcher (2026-12-15) and
> works; it was not timed with and without the sandbox.

Two layers, both in `lib/launch.sh`.

**1. llama-server's own switches.** Everything here is off by default
upstream; the launcher makes that non-negotiable.

| Closed | How |
|--------|-----|
| Server-side tools (`--tools`: `read_file`, `write_file`, `exec_shell_command`, ...), `--agent`, MCP | Refused as arguments; `--no-agent` passed last |
| Configuration through the environment | Every `LLAMA_ARG_*` is unset: llama-server reads each option from one (`LLAMA_ARG_TOOLS`, ...) |
| Client reading host files (`--media-path`), server writing them (`--slot-save-path`, `--log-file`, `--log-prompts-dir`), `POST /props` | Refused |
| Downloads (`-hf`, `--model-url`, ...) | Refused; `--offline` |
| Web UI, MCP proxy, `/slots` | `--no-ui`, `--no-ui-mcp-proxy`, `--no-slots` |
| Binding every interface | `0.0.0.0` and `::` refused |

**2. macOS sandbox (`sandbox-exec`).** For what a flag cannot promise: a bug
in the server, or behaviour with no off switch. v1.1.1 has two of the latter:
it downloads `image_url` links itself, and it runs `ffmpeg` for video input.

| Denied to the server process | |
|------|---|
| Reading `/Users`, `/Volumes`, `/private/tmp`, `/private/var/folders` | Except the directories holding the binary, the GGUFs in use, and a private scratch directory |
| Writing anywhere | Except that scratch directory and Metal's shader cache |
| Outbound network | All of it. Inbound only on the serving port |
| Starting any other program | Including a shell and `ffmpeg` |
| Opening apps or URLs, Apple Events, clipboard, writing preferences | |

What it does **not** do:

- **It is a deny-list, not a jail.** System files outside those roots stay
  readable, and Mach and IOKit services stay reachable, because Metal needs
  them and enumerating exactly which requires iterating on the real machine.
- **It does not authenticate clients.** Anything that can reach the bind
  address can use the model. Set `LLAMA_API_KEY` if the bridge is shared.
- **It does not cover `qwen3.8-27b.sh` or `qwen3.6-27b.sh`.**
- `sandbox-exec` is marked deprecated by Apple, though it still ships and is
  what Bazel and Nix use. The alternative with a hard boundary, running the
  server inside the VM, gives up Metal.

Verify and inspect:

```bash
# Runs ls/cat/touch/sh/nc under the same profile and checks each is denied
~/.config/llama-server/tools/sandbox-selftest.sh

# Print the profile a launch would use, without launching
LLAMA_SANDBOX_PRINT=1 ~/.config/llama-server/models/qwen4-35b-a3b.sh
```

The self-test cannot tell whether Metal still works inside the sandbox; only a
launch can. After a macOS or llama.cpp upgrade, compare prompt-processing
speed with `LLAMA_SANDBOX=0` once -- a silent CPU fallback looks like the
`-ngl 0` row in the performance notes. Denials are logged by the kernel under
the `Sandbox` sender (Console.app).

If llama.cpp's libraries live under `/Users` (a Homebrew prefix other than
`/opt/homebrew` or `/usr/local`), add that prefix to `LLAMA_SANDBOX_READ`.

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

## Parameter Reference (Qwen4 architecture)

Sources: https://huggingface.co/Qwen/Qwen4-35B-A3B and
https://huggingface.co/Qwen/Qwen3.8-Flash-Next. Both cards publish the same
two sets, which are also the Qwen3.8 values above; `profiles/qwen4/` holds
them separately so the generations can diverge.

| Use Case | temp | top_p | top_k | presence_penalty |
|----------|------|-------|-------|-----------------|
| Thinking / coding | 1.0 | 0.95 | 20 | 0.0 |
| Non-thinking | 0.7 | 0.80 | 20 | 1.5 |

Qwen4-35B-A3B also takes `reasoning_effort` (`xhigh`, `high` -- the default --
`low`, `off`) per request; `enable_thinking=false`, which the `instruct`
profile sets, is equivalent to `off`.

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
