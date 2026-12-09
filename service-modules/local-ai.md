# @clanarchy/local-ai

Self-hosted inference, voice, vision and image generation on ernst. Every
listener is loopback or a point-to-point veth; the one hostname
(`chat.goclan.org`) sits behind Traefik and Authelia.

| Role | What it is |
|---|---|
| `inference` | llama-swap on `127.0.0.1:11434`; spawns one `llama-server` (ROCm) per model, one exclusive GPU group, idle unload |
| `models` | Declared model set in `/srv/state/local-ai/models`, hash-verified |
| `speech` | whisper.cpp behind llama-swap, OpenAI `/v1/audio/transcriptions`, CPU |
| `imagegen` | ComfyUI (`pkgs/comfyui`) behind llama-swap, exclusive with the LLM |
| `webui` | Open WebUI container on VLAN 90 |
| `search` | SearXNG container, the only door to the internet |
| `agent` | mneme (`pkgs/mneme`): memory, web and document search, images; Ollama protocol to Home Assistant, OpenAI to the rest |
| `voice` | `wyoming-faster-whisper` (10300) and `wyoming-piper` (10200) for Assist, CPU |
| `opencode` | OpenCode plus its config, local or over the ssh tunnel |
| `ollama` | miralda only (iGPU; runs on CPU) |

The live instance is `local-ai` in `clan.nix`.

## Rules that bite

- **llama.cpp, not Ollama.** An over-long prompt gets HTTP 400 naming both token
  counts. Ollama answers 200, drops the head (system message, tools) and the
  model invents the rest. That still applies to miralda's Ollama.
- **Ports.** 11434 on ernst, 11435 on the laptops (`ollama-tunnel.service`,
  forward-only key). `curl -s localhost:11435/v1/models` shows what you reached.
  Do not rename the shared var `ollama-tunnel-ssh`: it rotates the key everywhere.
- **Models are declared.** URL, hash and `contextLength` (required) in one
  attrset. The fetch is a timer, not part of a deploy: after adding a model run
  `systemctl start llama-models-fetch`. A hash mismatch fails and leaves the file.
- **The card is shared with the TV.** `vram.totalMiB = 24560`,
  `vram.reserveMiB = 1600`, and per model a measured `residentVramMiB`; a model
  that does not fit fails evaluation. Measure with `display-manager` stopped and
  under load, take the highest reading. To make a model fit use `--n-cpu-moe N`
  or a `q8_0` KV cache; never lower the reserve
  ([incident](../docs/incidents/ernst-card1-vram-starvation-2026-10-09.md)).
- **Thinking is off by default** on the server; a client asks for it with
  `chat_template_kwargs.enable_thinking`.
- **Whisper runs on CPU** and is outside the GPU group on purpose. Assist uses
  its own STT (faster-whisper, Wyoming); neither speaks the other's protocol.
- **ComfyUI needs `--use-split-cross-attention`** on ROCm; without it images are
  sharp and unrelated to the prompt. After a torch or ROCm bump, "a photograph
  of a red apple on a white table" must show an apple.
- **Open WebUI**: `ENABLE_PERSISTENT_CONFIG = "False"` keeps the environment
  authoritative. Per-model settings are runtime state: after a model change set
  `vision`, `image_generation` and Function Calling = Native under Workspace →
  Models. Check with
  `sqlite3 /srv/state/open-webui/data/webui.db "select id, json_extract(meta,'$.capabilities'), json_extract(params,'$.function_calling') from model;"`.
- **Benchmark before switching a model, its window or its KV cache type**:
  `scripts/ai-bench.py --model <name>`. On qwen3-coder a `q8_0` KV cache halved
  tool-call reliability without the tool-call rule OpenCode ships.

## mneme and its memory

mneme injects the constitution (`pkgs/mneme/soul/`, read-only) and the memory
index into every turn, then runs its own tools (memory, `web_search`,
`document_search`, `generate_image`) for at most four rounds. Home Assistant's
tools pass through. `generate_image` evicts the LLM (about 15 s each way).

```
/srv/state/mneme/wiki/     git repository, uid 3039
  index.md  log.md         generated / append-only
  00-core/                 facts only you edit; the agent cannot write here
  01-people/ 02-devices/ 03-routines/ 04-facts/     written by the agent
```

A page needs `title`, `summary` and `updated` front matter; without a `summary`
retrieval cannot find it. No embeddings: the index is matched by keyword.

```bash
git -C /srv/state/mneme/wiki log --since=1.week --stat   # what it learned
git -C /srv/state/mneme/wiki revert <sha>                # take a fact back out
systemctl start mneme-lint                               # rebuild the index now
```

`mneme-lint.timer` rebuilds the index nightly and reports pages without a
summary, duplicates and stale pages. It never deletes and never calls the model.

## Operating it (on ernst, as root)

```bash
curl -s localhost:11434/v1/models | jq -r '.data[].id'                 # served
curl -s localhost:11434/running | jq -c '.running[] | {model, state}'  # resident
echo $(( $(cat /sys/class/drm/card1/device/mem_info_vram_used) / 1048576 )) MiB
journalctl -u llama-swap -f            # includes llama-server output
journalctl -u llama-models-fetch
```

| Symptom | Cause |
|---|---|
| A model 404s that exists on disk | Not declared, or under another key; `/v1/models` is the truth |
| A new model 404s after a deploy | Not fetched yet: `systemctl start llama-models-fetch` |
| `llama-models-fetch` reports `MISMATCH` | File and declared hash differ; decide which is wrong |
| A deploy seems to hang | `systemctl list-jobs`: a running fetch is a download (`*.part` grows) |
| OpenCode tool calls fail | Its `instructions` (tool-call rule) are not reaching the model |
| "Model is not vision capable" | Per-model capabilities missing after a model change |
| Image request returns text only | Image toggle not used, or `image_generation` not set |
| A tool "does not work" from mneme | Its peer is missing from the unit's `IPAddressAllow` (a timeout, not a refusal) |
