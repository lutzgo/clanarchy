# @clanarchy/local-ai

Self-hosted inference, voice, vision and image generation. **Nothing leaves the
house**: every listener is loopback or a point-to-point veth; the one hostname
(`chat.goclan.org`) is behind Traefik + Authelia on the LAN.

| Component | Package | Role |
|---|---|---|
| llama-swap | `pkgs.llama-swap` | Front door on `127.0.0.1:11434`; GPU arbitration (one exclusive group) and idle unload (`ttl`) |
| llama.cpp | `pkgs.llama-cpp` (ROCm, gfx1100) | `llama-server`, **spawned per model by llama-swap**. No router mode |
| whisper.cpp | `pkgs.whisper-cpp` | `whisper-server`, OpenAI `/v1/audio/transcriptions`, CPU |
| ComfyUI | `service-modules/pkgs/comfyui` | Image generation, spawned by llama-swap like `llama-server` |
| Open WebUI | `pkgs.open-webui` | Browser client, nspawn container on VLAN 90 |
| mneme | `service-modules/pkgs/mneme` | Household agent in front of llama-swap (memory, web search, images) |
| OpenCode | `pkgs.opencode` | Terminal coding agent, local or tunnelled |

## Roles

| Role | What it does |
|---|---|
| `inference` | llama-swap, loopback only; optional SSH-forward key (`remoteClients`) and point-to-point listeners (`exposeOn`) |
| `models` | Declared model set, fetched to `/srv/state/local-ai/models` (zdata), hash-verified at boot |
| `speech` | whisper.cpp, a llama-swap backend (CPU) |
| `imagegen` | ComfyUI, a llama-swap backend, exclusive with the LLM |
| `webui` | Open WebUI container |
| `agent` | mneme: Ollama protocol to Home Assistant, OpenAI to everything else |
| `voice` | `wyoming-faster-whisper` (10300) + `wyoming-piper` (10200) for Assist, CPU |
| `opencode` | `pkgs.opencode` + `~/.config/opencode/config.json` |
| `ollama` | Legacy, miralda only (iGPU, shared RAM; a different problem) |

## Why llama.cpp and not Ollama

Ollama answers an over-long prompt with **HTTP 200**, keeps the tail and drops
the head, where the system message and tool definitions live; measured, it then
fabricates answers about the dropped part. llama-server answers **400** and
names both token counts. That is the reason (SN1); decode speed was within
noise. One layer: llama-swap spawns `llama-server` per model with its own
`-c`, KV cache type, `--jinja` and `--mmproj`; the earlier router layer added
nothing and its phantom `default` model hung requests.

## Facts to know before changing it

**Port 11434 on ernst, 11435 on the clients.** llama-swap took Ollama's port, so
clients and the jens tunnel (`permitopen="127.0.0.1:11434"`) kept working. The
forward is `localhost:11435 → ernst:11434` everywhere, because miralda's own
Ollama is on 11434. `curl -s localhost:11435/v1/models` tells them apart.
The tunnel key is the shared var `ollama-tunnel-ssh` (historical name; renaming
a shared generator rotates the key everywhere and breaks deploys mid-rename).
`ollama-tunnel.service` is a system unit with no start limit: laptops lose the
link on every sleep.

**Models are declared, not pulled.** One attrset feeds the fetcher and the
llama-swap config. `contextLength` is **required, no default**: the window moves
only when someone edits that line. Check every URL and hash before committing
(`nix store prefetch-file --hash-type sha256 --json <url>`). A hash mismatch
fails hard and leaves the file alone. The fetch is a **timer**
(`OnBootSec=30s`, `restartIfChanged = false`), not on the deploy path: a
deploy that adds a model does not fetch it; run `systemctl start
llama-models-fetch`.

**The card is shared with the television.** The exclusive group only arbitrates
llama-swap's children; the TV session is outside it and aborts on ENOMEM
([incident](../docs/incidents/ernst-card1-vram-starvation-2026-10-09.md)). So:
`vram.totalMiB = 24560` (`mem_info_vram_total`), `vram.reserveMiB = 1600`, and
per model a **measured** `residentVramMiB`; an assertion fails evaluation when a
model plus the reserve does not fit, a missing measurement warns. Measure with
`display-manager` stopped and **under load**, and declare the highest reading
(the KV cache grows ~200 MiB past the load-time figure). Do not lower the
reserve to fit a model; use `--n-cpu-moe N` in `extraArgs`. Also arbitrating
the card: the htpc role's `gpu.preempt.units` and its crash-loop breaker. A
503 gate in front of karakeep was tried and removed (2026-10-12): it saved no
bookmark and cost five fixes and an outage.

**Speech runs on the CPU, deliberately outside the GPU group.** The ROCm build
of whisper.cpp links HIP but ships no loadable `libggml-hip.so`, so it falls back
to CPU (5.2 s for 11 s of audio). Putting it in the group would evict the LLM
for nothing. If that packaging gap closes, add it to the group. Two STT engines
exist on purpose: whisper.cpp (OpenAI protocol, Open WebUI, language pinned for
dictation) and faster-whisper (Wyoming, Assist, `auto`); neither speaks the
other's protocol or loads the other's weights. The Wyoming models are pulled at
runtime (directory layouts, `DynamicUser`); acceptable because they carry no
state. Wake word stays on the Voice PE satellite.

**mneme** sits between Home Assistant and llama-swap because that is where the
constitution and the memory index are injected; the protocol it presents is
therefore free. It speaks Ollama's `/api/chat` (the integration HA had when it
was built) and OpenAI `/v1/chat/completions`. Ollama has no `tool_call_id`;
mneme pairs tool results **by position**, pinned with eleven other behaviours by
`pkgs/mneme/test_mneme.py` at build time. It drops `keep_alive` (llama-swap owns
residency) and `num_ctx` (the window is fixed by `contextLength`). Its own
tools (memory, `web_search` via SearXNG, `generate_image` via ComfyUI, which
evicts the LLM) run in an internal loop of at most 4 rounds and never reach HA;
HA's tools pass through untouched. Recall is injected every turn, not left to a
tool call. Images go to `/srv/state/mneme-images/` and are served by the
Traefik container as `https://ha.goclan.org/local/mneme/<name>.png`. The `/v1`
surface offers no tools (byte passthrough). Operating the memory:
[agent memory](../docs/guides/agent-memory.md). Newer Home Assistant has a native
`llama_cpp` integration; switching to it is a browser-side change against the
same daemon.

**ComfyUI is built, not pinned.** No container image worked (AMD's has no gfx1100
kernels; the popular one runs mutable code from a volume), and llama-swap (user
`llama`) cannot start or stop a rootful container, so it could never have
arbitrated one. The derivation reuses cached ROCm torch by overriding the
package set. Checkpoints come from `roles.models` with `servedByLlama = false`
and a `subdir` (= ComfyUI category), mapped through a generated
`extra_model_paths.yaml`.

- **`--use-split-cross-attention` is mandatory on ROCm.** Without it, SDPA
  cross-attention on torch 2.11 + ROCm 7.2 / gfx1100 returns sharp images of the
  wrong thing; every other signal looks healthy. After a torch/ROCm bump,
  re-run the apple test: "a photograph of a red apple on a white table" must
  show an apple.
- **`COMFYUI_WORKFLOW_NODES` must be set**, or Open WebUI substitutes nothing
  and ComfyUI rejects the workflow (Open WebUI only logs a 400). The ids refer
  to Open WebUI's bundled workflow; replacing the workflow means replacing the
  list in the same change.
- **Image editing is separate** and ships no default workflow; ours is the
  generation graph with `LoadImage → ImageScaleToTotalPixels (1 MP) →
  VAEEncode`, `denoise = 0.75`. The rescale is required: a phone photo asks for
  42 GiB and fails silently. Do not map `steps` (it would write `null`) or
  `width`/`height` (no latent node).
- Deliberately absent: `comfy-angle`, the native `comfy-aimdo` offloader,
  `comfy-kitchen`'s compiled kernels, ComfyUI-Manager (nodes are derivations).

**Open WebUI** reaches llama-swap over `fdca:fe91::1` and ComfyUI through
llama-swap's `/upstream/comfyui` (same bridge, starts it through the swap path).
Forward-auth decides whether a request arrives, OIDC whose it is.
`ENABLE_PERSISTENT_CONFIG = "False"` is load-bearing: otherwise the database wins
over the environment after first launch. It is unfree in nixpkgs (branding
clause, waived under 50 users); the allowance lives in the container's nixpkgs.

**Per-model settings are runtime state, keyed on the model id**, and Nix cannot
set them. After a model change, in Workspace → Models → *(model)* set:
`vision`, `image_generation` (else the Image toggle never appears) and
Function Calling = **Native** (Open WebUI only special-cases `legacy`, which
forces search/image handlers on every turn; the current model makes 20/20 valid
tool calls). Check:
`sqlite3 /srv/state/open-webui/data/webui.db "select id, json_extract(meta,'$.capabilities'), json_extract(params,'$.function_calling') from model;"`.
Asking the chat model for a picture does nothing; generation is the Image
toggle or the image button on a reply.

**OpenCode**: one `provider.<id>` per endpoint (`npm =
"@ai-sdk/openai-compatible"`, `options.baseURL`, a `models` map, which is
required). Fallback between providers is manual (`/models` in the TUI;
`ai-status` shows what answers). `contextBudgetTokens` is per machine; on
miralda it is sized for ernst, so the 4096 Ollama fallback reintroduces SN1.

**miralda keeps Ollama** for a 7B on its iGPU (shared RAM,
`HSA_OVERRIDE_GFX_VERSION = "11.0.3"`, which does not work: it runs on CPU).
SN1 is live there; pin `contextLength`.

## Usage

The live instance is `local-ai` in `clan.nix`. Shape:

```nix
local-ai = {
  module.input = "self";
  module.name = "@clanarchy/local-ai";
  roles.inference.machines.ernst.settings = {
    remoteClients.enable = true;
    exposeOn = [
      { name = "webui"; address = "fdca:fe91::1"; allowedSource = "fdca:fe91::2"; }
    ];
  };
  roles.models.machines.ernst.settings.models = { /* url, hash, contextLength, … */ };
  roles.agent.machines.ernst.settings.model = "qwen3.6-35b-a3b";
  roles.opencode.machines.jens.settings = {
    user = "lgo";
    providers = [{ id = "ernst"; label = "llama.cpp (ernst)"; port = 11435; models = [ "qwen3.6-35b-a3b" ]; }];
    defaultModel = "ernst/qwen3.6-35b-a3b";
    tunnel.enable = true;
  };
};
```

## Operating it (on ernst)

```bash
curl -s localhost:11434/v1/models | jq -r '.data[].id'                 # served
curl -s localhost:11434/running | jq -c '.running[] | {model, state}'  # resident
echo $(( $(cat /sys/class/drm/card1/device/mem_info_vram_used) / 1048576 )) MiB
curl -s localhost:11434/metrics | head
journalctl -u llama-swap -f            # includes llama-server output
journalctl -u llama-models-fetch
```

## Troubleshooting

| Symptom | Cause |
|---|---|
| A model 404s that exists on disk | Fetched but not declared, or under another key; `/v1/models` is the truth |
| A new model 404s after a deploy | The fetch is off the deploy path: `systemctl start llama-models-fetch` |
| `llama-models-fetch` reports `MISMATCH` | File and declared hash differ; it is not overwritten. Decide which is wrong |
| A deploy seems to hang | `systemctl list-jobs`: a running `llama-models-fetch` is a download (`*.part` grows) |
| OpenCode tool calling drops to ~13 % | The `<tool_call>` instructions file is not reaching the model: check `instructions` in its config |
| "Model is not vision capable" on a capable model | Per-model capabilities missing after a model change (above) |
| Image request returns text only | Image toggle not used, or `image_generation` capability not set |
