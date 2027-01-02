# Standing notes

Not invariants — an invariant is a property of the **system** that a milestone
must design around. These are properties of the **ground** a milestone stands
on: hazards that live in a file somebody will edit for an unrelated reason, and
decisions the fleet owes itself but has not made. They are here rather than
inside the change that discovered them precisely because the person who trips
over them will not be reading that change.

## SN1 — The model tag silently sets the context window

**Ollama derives `num_ctx` from the model when it is not set explicitly.**
Measured on 2026-08-25: `qwen3-coder:30b` on ernst → **32768**;
`qwen2.5-coder:7b` on miralda → **4096**. So editing the `models` list in
`clan.nix` — which is what `service-modules/local-ai.nix`'s `models` option
invites — **changes the context window fleet-wide, with no diff that shows it.**
A one-word edit that reads as "use the smaller model" is actually "quarter the
context and break tool calling", and nothing in the review says so.

The consequence is not degraded output, which is what makes it dangerous.
Measured at `num_ctx = 8192`: a **17,083-token** file (`containers/arr/`) was
silently truncated to **4,098** tokens. HTTP 200, no flag, no warning anywhere in
the response. Truncation **keeps the tail and drops the head** at roughly
`num_ctx/2` — and the system message and tool definitions live at the front, so
**tool calling went to 0/6**. Asked for a fact from the dropped head, the model
did not decline: it **invented a plausible, placeholder-shaped MAC address**
(`00:11:22:33:44:55` in place of `02:00:00:90:00:05`) — precisely the kind of
value that survives a skim of a diff.

**So `num_ctx` must be set explicitly wherever the model is declared, and the
two must be reviewed together.** A model-tag change is a context change until
proven otherwise.

**CLOSED 2026-08-26 at the place the hazard lives.** `roles.ollama` now carries
a `contextLength` setting and both machines set it explicitly — ernst 32768,
miralda 4096. The window no longer moves when `models` is edited, and the two
now sit adjacent in `clan.nix` so a review sees both. The hazard is recorded
rather than deleted because it returns the moment a **new** machine joins
`roles.ollama` without setting it: the option defaults to `null`, which restores
exactly the model-derived behaviour above. **Adding a machine to that role means
setting its context.**

A second hazard of the same shape was found while closing this one and is worth
reading together with it: `kvCacheType = "q8_0"` roughly **halves tool-call
reliability** (83% → 38%) unless the client's system prompt explicitly demands
the `<tool_call>` wrapper — a server-side VRAM optimisation whose cost lands in
a different component and appears in no readback. Measured, interleaved, n=30
per arm. Both are documented in `service-modules/local-ai.md`.

Cross-referenced from M11 (which measured
it) and M15 (whose entire VRAM budget depends on it).

**WHERE THE CONTEXT LIVES NOW — updated 2026-09-09 by
M19, and the hazard is now SPLIT.**

On **ernst**, both halves of this note are closed, at the mechanism rather than
by documentation:

- **The window lives on the model.** `roles.models` declares each model as
  `{ url, hash, contextLength, kvCacheType }`, and **`contextLength` has no
  default** — a model cannot be declared without someone stating its window. The
  same attrset renders both the fetcher and llama-server's preset INI, so there
  is no second place for it to disagree with itself. Editing which model is
  served can no longer move the context of another one, because there is no
  longer a global `OLLAMA_CONTEXT_LENGTH` for them to share.
- **Exceeding it is now LOUD.** llama-server answers an over-long prompt with
  **HTTP 400 `request (16694 tokens) exceeds the available context size (8192
  tokens)`**. The silent-truncation behaviour this note exists to warn about is
  an ollama property, not a general one.

On **miralda** the note stands **completely unchanged**, and that is the reason
it is not being deleted. miralda still runs `roles.ollama` — deliberately; M19
scoped itself to the discrete-card case and an iGPU running out of shared system
RAM is a different question. So the HTTP 200, the tail-kept/head-dropped
truncation and the fabricated answer are all still live there. Re-measured
2026-09-08 on ollama 0.32.3: a 16,694-token prompt became **4,098** tokens and
the model invented `00:00:00:00:00:00` for a fact from the discarded head — a
*different* fabrication from M11's `00:11:22:33:44:55`, which is itself the
point. It is not a memorised wrong answer; it is a fresh invention each time.

**So: adding a machine to `roles.ollama` still means setting its context.
Adding one to `roles.models` cannot fail to.**

The `q8_0` half of this note is also superseded on ernst and only there. It cost
tool-call reliability under ollama at a baseline system prompt; with the
`<tool_call>` reinforcement in place it costs nothing on either server, so the
KV choice is now purely speed-for-context — and at ernst's declared 32768 window
`f16` fits with 2761 MiB to spare, so **the fleet default reverted to `f16`**.

## SN2 — IPv6 is off on the WAN path, by decision

ernst's line is a static full stack (public IPv4 and native IPv6, no CGNAT).
The fleet is IPv4-only toward the internet **by decision** (M18, 2026-09-03),
not by the accident of copied `IPv6AcceptRA = false` lines. The hazard it
answers: IPv6 has no NAT backstop, so an RA reaching VLAN 90 would make every
container globally addressable behind an IPv6 ruleset nobody has audited.

**The mechanisms, each checkable:**

- **No IPv6 address in the Traefik netns**: `LinkLocalAddressing = "no"` on its
  `10-eth0` network unit. Proof: `ip -6 addr show dev eth0` and
  `ip -6 route show` are empty there (`lo`'s `::1` is expected). Traefik's
  listeners are dual-stack sockets regardless; they just have nothing to be
  reached on.
- **The UDM-Pro WAN forward is IPv4 only**; no v6 forward exists.
- **CrowdSec**: `nftables.ipv6.enabled = false` (no ban chain that could never
  match).
- **An alert, ernst only**: `exporters.ipv6Guard` emits
  `clanarchy_ipv6_global_addresses`, and `UnexpectedIPv6GlobalAddress` fires on
  any non-ULA global address, or when the collector goes silent. Not on the
  laptops: a café's v6 prefix is routine there and would train everyone to
  ignore the alert.

**Not audited, and must not be read as audited:** the UDM-Pro's IPv6
ruleset. The decision does not need it to be correct; it needs nothing to
listen on v6. Any future service in another netns that must be reachable from
outside needs the first mechanism too; copying a `0.0.0.0:` bind does nothing.

**Lessons from getting it wrong three times on one day (2026-09-07):** Go opens
a dual-stack socket for `0.0.0.0` (`IPV6_V6ONLY=0`), so the bind is no control;
`disable_ipv6` sysctls do not remove the address (systemd-sysctl runs before
the netns's `eth0` exists, and networkd rewrites the key);
`LinkLocalAddressing = "no"` works, and the neighbouring units already used it.
Measure the deployed system before calling something a control.

**Re-open when:** `UnexpectedIPv6GlobalAddress` fires (an incident, not a
note); `ss -ltnH -f inet6` in the Traefik netns shows a listener *and* the
netns has a v6 address; anything sets `IPv6AcceptRA = true` on VLAN 90; the
UDM-Pro enables RAs or DHCPv6 on Services; or a service must be reachable over
v6 from outside (then the ruleset audit becomes a standing cost).

## SN3 — A broken instrument is indistinguishable from a bad result

M11's session very nearly recorded a tool-calling score of **0/10** for
`qwen3-coder:30b` and wrote the conclusion that follows from it. The true score
was **28/40**. The difference was a `jq` scoping bug in the session's *own*
grader (`$a|has(.)` rebinds `.` to `$a`) — a defect in the measuring apparatus,
producing a damning number about the thing being measured.

That is the same epistemics as SN1's truncation finding, seen from the other
side. There, a silently truncated context is indistinguishable from a stupid
model. Here, a silently broken grader is indistinguishable from a stupid model.
In both cases the observation is confident, internally consistent, and about the
wrong subject.

**This repo already knows the answer and has paid for it twice.** M3's synthetic
hardlink proof carries a **negative control** — the same file at `0644`, which
*must* fail with `EPERM` — for exactly this reason: without it, the test cannot
distinguish a working chain from root bypassing the check, which is what an
earlier revision of M3's own plan did. M6 found a zedlet that had never once
delivered a notification, because it discarded curl's stderr and therefore could
not report its own failure.

**The rule: check the instrument before believing a number, and especially
before believing a number that confirms what you expected.** A measurement that
agrees with the prediction gets less scrutiny than one that contradicts it, which
is precisely backwards — the confirming result is the one whose harness nobody
re-reads. In practice this means: a negative control wherever one is possible
(M14 owes one and its prompt says so), and a sanity path wherever one is not.

**Why this is a standing note and not a tenth invariant.** The nine invariants
are each a property of the *system* with a *mechanism* behind it — a dataset
boundary, a firewall rule, a tier, a directory. A milestone respects them in its
**design**. This is a rule about **method**, it binds every milestone's test plan
rather than any milestone's architecture, and it has no mechanism to point at.
Filing it as invariant #10 would dilute a list whose value is that every entry
names something concrete you can go and check.

## SN4 — A failed oneshot on a timer is silent

**Found by M14, the expensive way.** Soularr ran every 15 minutes for a day and
failed every single time:

```
cat: /run/arr-api-keys/lidarr-api-key: Permission denied
```

Roughly ninety consecutive failures, and **nothing anywhere said so**. The
service was `active (waiting)` because that is the *timer's* state; the unit
itself was `inactive (dead)` with a stale `Result=exit-code` that no dashboard
looks at. `systemctl list-units --failed` was **empty** — a oneshot that failed
and was then re-triggered does not stay in the failed set. The symptom reached
a human only as "nothing has downloaded", days later, with no obvious place to
look.

**The rule: a timer-driven unit needs an alert, or it does not need to exist.**
A long-running service that dies is loud — the port stops answering, the
container restart-loops, someone notices within minutes. A oneshot has none of
that: its whole lifecycle is "start, exit, disappear", and a failing exit looks
identical to a successful one from every angle except its journal.

**Concretely, for this fleet:** anything on a timer needs either a Prometheus
alert on `node_systemd_unit_state{state="failed"}` for that unit, or an
`OnFailure=` handler that reaches ntfy. M6 already scrapes systemd unit state on
every machine, so the exporter half exists and only the alert rule is missing.
This is owed by `soularr`, `recyclarr` and every future timer.

**Why this is a standing note and not an invariant**, on SN3's own test: it is a
rule about *method* — how a milestone must make its work observable — not a
property of the system with a mechanism to point at. It binds every milestone
that adds a timer, and no milestone's architecture.

---

## SN5 — A prompted clan var blocks EVERY deploy in the fleet, not just its own machine

**Measured 2026-09-11**, on the first `clan machines update ernst` of M22. The
command stopped before it built anything, prompting for a var belonging to
**jens**:

```
Prompting value for immich-api-key/api-key for machines: jens
Immich API key for lgo on https://photos.goclan.org … (hidden):
termios.error: (25, 'Inappropriate ioctl for device')
```

It is not a quirk of that var. It is what the command does:

```python
all_machines = list(flake.list_machines_full().values())
…
run_generators(all_machines, full_closure=False)
```
— `clan_cli/machines/update.py`

**`clan machines update <machine>` runs the generators for every machine in the
flake**, then updates the one named. So an unanswered prompt anywhere — on a
laptop that is switched off, on a machine nobody has deployed in a month —
stops a deploy of an unrelated machine, before it evaluates anything.

**Two consequences, and the second is the one that bites.**

*It needs a TTY.* Any deploy driven by a script, a CI job or an agent dies at
`termios.tcgetattr` rather than failing cleanly, and the error names neither the
machine nor the var in its message.

*A prompted var whose value cannot exist yet is a DEADLOCK, not an ordering
hazard.* This is the real trap and it is easy to build by accident. The rule
this repo had was `traefik-acme`'s — **GENERATE BEFORE YOU DEPLOY** — and it is
correct *there*, because a Cloudflare API token exists independently of this
fleet and can be minted at any time. It does not generalise. A credential
**issued by a service this clan hosts** cannot be generated before that service
is deployed, and declaring a prompt for it blocks the very deploy that would
make it obtainable — plus every other deploy until someone breaks the cycle.

M22 built exactly that and had to be changed on deploy day: the laptop uploader
now ships `clanarchy.immich.upload.enable = false`, so the generator is not
declared at all, and enabling it is a deliberate second step after the accounts
exist. (That uploader is retired since 2027-01; its successor,
`darktable-immich-key`, passes the test below: Immich and its accounts exist.)

**The test to apply before adding a prompted generator.** Ask: *can this value
be obtained right now, with the fleet in whatever state it is in?*

- **Yes** — an external credential (Cloudflare, IVPN, an indexer API key, a
  password the operator chooses). Prompt away; `traefik-acme`'s rule applies.
- **No** — it is issued by something this clan runs. Then **the consumer must
  ship disabled**, so the generator is not declared until the value exists.
  Gating on an option is the mechanism; `lib.mkIf cfg.enable` around the
  generator is all it takes.

**What must NOT be done instead**, because both are worse and both look
tempting at the prompt: answering blank (it stores nothing, `.path` becomes
`/no-such-path`, and every later deploy re-prompts — this took RomM down on
2026-09-07), and answering with a placeholder (the service authenticates with
garbage and fails at runtime instead of at deploy time, which is the direction
this repo spends its effort avoiding).

**Why this is a standing note and not an invariant**, on SN3's own test: it is a
property of the *ground* — a hazard living in `clan_cli`, which nobody edits and
everybody stands on — rather than a property of this system's architecture. It
binds every future milestone that adds a secret, and no milestone's design.

**Worth reporting upstream**, alongside the `Domains=skynet.lan` item in the
backlog: running every machine's generators for a single-machine update is at
best surprising, and the TTY failure mode has no non-interactive escape hatch
(`--no-check` is unrelated; there is no `--no-vars`).

---

