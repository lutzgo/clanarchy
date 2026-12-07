# App-API ingress: the services apps talk to

Nine hostnames on ernst are reachable from the public internet **without
Authelia in front of them**. This page is why, what compensates, and how to
verify it works.

The mechanism lives in `machines/ernst/containers/ingress-policy.nix`. Read
that file before changing a middleware; this page is the operator's half.

## The one rule

> **Can every client of this hostname render a login page and follow a 302?**

That is the whole test. It is **not** "admin versus household" — Jellyseerr is
a household service and *is* behind Authelia; Audiobookshelf is a household
service and is *not*.

| Answer | Category | What authenticates |
|---|---|---|
| Yes | `protectedHosts` / `householdHosts` | Authelia forward-auth, 2FA, per-user regulation |
| No | `appApiHosts` | the application's own accounts |

Forward-auth is a **redirect protocol**. An app holding a bearer token has no
browser to render the portal, so it reports an opaque network error and the
user concludes the server is broken. If someone reports *"works in the browser,
fails in the app"*, check this first — it is almost always the cause.

### The exempt nine

| Host | Clients that force the exemption |
|---|---|
| `jellyfin` | TV apps, Android/iOS, Chromecast senders, DLNA |
| `audiobookshelf` | the ABS mobile and TV apps (bearer token) |
| `komga` | Komelia, Mihon's Komga extension, OPDS v1/v2 readers |
| `navidrome` | every Subsonic client — the credential is a **query parameter**, by protocol definition |
| `cwa` | OPDS (basic auth), Kobo (device token **in the URL path**), KOReader `/kosync` (RFC 7617) |
| `photos` | the Immich app on two phones (bearer token), the Kodi add-on on the TV (`x-api-key`), **and shared album links** |
| `cloud` | the Nextcloud desktop sync client on three laptops, DAVx5 on the phones, and **vdirsyncer on a headless user timer** — all app passwords over `/remote.php/dav/**` |
| `ha` | the Home Assistant companion app — a bearer token over a **long-lived WebSocket**, and a background location reporter with no user present |
| `karakeep` | the Karakeep browser extension and the **Floccus** bookmark-sync adapter — bearer tokens, no cookie jar, and **this repository installs both** |
| `music` | Music Assistant's Android apps (Ensemble, MassDroid) and the companion: MA's own login over a **long-lived WebSocket** (`/ws`), plus Sendspin playback over `/sendspin`. Public since 2026-11-16 (ledger L25) |

**`karakeep` is the one row to read twice.** Every other exemption above is
argued from a client somebody *might* install. This one is argued from clients
declared in this repository, on machines it deploys —
`service-modules/software.nix`, `clan.nix` and
`modules/users/lgo/browsers.nix` put the Karakeep extension and
Floccus into all four of lgo's browsers on miralda and jens. Moving the name to
`protectedHosts` would break an **unattended** sync between two laptops, and
the symptom is bookmarks quietly failing to propagate rather than an error
anyone sees.

**`miniflux` was briefly on this list and is the only name ever to leave it.**
It was exempted on an argument about Miniflux's Fever and Google Reader APIs —
protocols that genuinely cannot follow a 302, and that nobody here uses. When
off-LAN access was wanted a day later, the cheap move would have been to add it
to `wanExposed` as it stood, putting an unauthenticated vhost on the internet.
Instead it moved to `protectedHosts`, so the public path is rate-limit →
forward-auth → 2FA. **The cost is permanent and one-directional**: no native
RSS reader can connect to that hostname again, on the LAN or off it. Moving a
name back up this way is an ingress change with a ledger row (L18), not a
preference.

**The rule it illustrates**, which this page's header states the other way
round: you may not leave `appApiHosts` to *fix a broken client*, but you may
leave it to *close a door nothing was using*.

**`karakeep` has no local password**, which is unusual for this list: `cwa`,
`cloud` and `ha` all keep their own accounts as a second credential store.
Karakeep sets `DISABLE_PASSWORD_AUTH` + `DISABLE_SIGNUPS`, so Authelia's OIDC
is the only way to obtain a session and an API token can only be minted from
inside one. The recovery path if Authelia is down is to fix Authelia — accepted
because nothing in the house depends on it, which is precisely the argument
`ha` cannot make.

### `home` is public and is NOT one of them

The service index (M26) is on the internet and is in **`protectedHosts`**, so
Authelia is in front of it on both entrypoints. It is named here because this
page is where someone goes to ask "which public names skip the portal", and a
public name absent from both the table above and this sentence looks like an
oversight.

It fails the one rule in the easy direction: its only client is a browser, so
there is no bearer token, no OPDS reader and no WebSocket a 302 could break.
The recent additions to the public set have all been exemptions — `photos`,
`cloud`, `ha` — so it is worth saying plainly that this one reverses the trend:
the public path is rate-limit → forward-auth → 2FA before the application sees
a byte, which is `chat`'s posture.

**The counts on this page are stale**: `storyteller`, `docs` and `mta-sts` were added without updating them, and `music` (L25) is now in the table too. The authoritative list is `appApiHosts` in `machines/ernst/containers/ingress-policy.nix`. The count has also moved in both directions: M27 added
`karakeep` and then took `miniflux` back out again. `home` is in neither
direction — it has never been exempt, and moving it there would be a decision
to stop authenticating the index, not a tidy-up.

A Kobo e-reader is the clearest case: there is no browser on the device at all.

#### `photos` is the sixth, and it breaks the pattern of the other five

Every other name in that table answers only to a **credential**. Immich answers
a **shared album link** to an anonymous caller — that is the feature, and it is
how a family member with no account here sees an album at all. Forward-auth
would not degrade it, it would remove it.

So the usual sentence — *"the application's own accounts are now the entire
boundary"* — is not the whole truth for this one. The accurate version:

- **the library** is bounded by Immich's accounts;
- **anything explicitly shared** is bounded by possession of a URL, from
  anywhere on the internet, until the link is revoked in the UI.

Those links are 128-bit random keys, which is the real control. Immich also
supports a **per-link expiry and password** — use both for anything that is not
meant to be world-readable, because nothing in this repo can set them and no
middleware in front of it can help.

`photos` is also the one name here whose first-run window is closed by a
**mechanism** rather than by speed: `IMMICH_ALLOW_SETUP` is `false` in
`containers/immich.nix`, and the public A record is created only after both
accounts exist. See the post-deploy checklist below.

#### `cloud` is the seventh, and it is back to the ordinary case

Nextcloud (M23) is in this list for the plain client-compatibility reason, not
for Immich's unusual one: **nothing on `cloud.goclan.org` is anonymous by
design.** Public share links exist, but they are off until somebody creates
one, and the exemption does not depend on them — it rests entirely on three
clients that cannot follow a 302, one of which (vdirsyncer, from a user timer
on miralda) has no display at all.

Two things about it are worth knowing before an incident:

- **The browser half is not unauthenticated.** `cloud` carries an Authelia
  **OIDC client** with `two_factor` — CWA's arrangement, where OIDC replaces
  the middleware rather than sitting beside it. If the login page shows only
  the local password form, the `nextcloud-provision` unit inside the container
  is what failed.
- **The compensating control that carries the most weight here is Nextcloud's
  own per-account brute-force throttle, and it has a prerequisite.** It keys on
  the client address, so `settings.trusted_proxies` in
  `containers/nextcloud.nix` must name Traefik — otherwise every request looks
  like `10.0.90.12` and one attacker locks out the household. Verify it by
  failing a login on purpose and checking which address Nextcloud reports.

`cloud` is also the one name in this table with **no `wanLoginPaths` entry**,
deliberately: `/remote.php/dav/**` is every sync request rather than a login,
and `/login/v2/**` is the poll the desktop client makes while a user adds an
account. Both matchers would break a client instead of an attacker. The
argument is written out at the `wanLoginPaths` map in `traefik.nix`.

#### `ha` is the eighth, and it is the only one where a 302 breaks a *handshake*

Home Assistant (M24) fails the one rule more completely than anything else in
the table. Every other entry speaks request/response, so the worst forward-auth
could do is break each call the same way. The companion app authenticates once
at `/auth/token` and then holds a **WebSocket** open at `/api/websocket` for the
life of the session — and a 302 on an HTTP `Upgrade` is not a login prompt an
app can act on. It is a handshake that never completes, and what the household
sees is a hub permanently stuck on "connecting".

**The app is also a sensor, not just a client.** Presence detection and zone
triggers work by the phone POSTing location to this hostname *while it is away
from the house* — which is precisely when it is off the LAN, and when nobody is
there to log in even if something could render a form. That is why `ha` is in
`wanExposed` at all: a hub reachable only on the home wifi cannot know anyone
has left it.

Two things about it are worth knowing before an incident:

- **Unlike `cloud` and `cwa`, there is no OIDC path behind it either.** Those
  two hand the browser half to Authelia's OIDC provider; core Home Assistant
  does not ship OIDC at this version, and the local account is the recovery
  path for a house whose lights are on this server. So Home Assistant's own
  accounts are the *entire* boundary, browser included — which makes the TOTP
  step in the checklist below a requirement rather than a suggestion.
- **The compensating control that carries the most weight is HA's own
  `ip_ban_enabled`, and it has the same prerequisite `cloud`'s throttle has.**
  It keys on the client address, so `http.trusted_proxies` in the guest's
  `configuration.yaml` (HAOS, see `service-modules/haos.md`) must name Traefik. Note the two are keyed
  differently and do not describe each other: Nextcloud's throttle is
  **per-account**, so a misconfigured proxy locks out the household; HA's ban is
  **per-source**, so a misconfigured proxy bans the proxy — and takes the whole
  house offline in a single stroke. Verify by failing two logins on purpose from
  a phone and checking which address HA counted.

`ha` **does** carry a `wanLoginPaths` entry, and it is the cleanest match in
that map: `/auth/login_flow` and `/auth/token` are genuinely distinct from the
data path, because everything else rides the one WebSocket. `/api/websocket`
must never be added to it — one request per ten seconds is fine for a login and
fatal for the reconnect storm after a network blip, when every client in the
house retries at once.

## It is enforced, not documented

`withWan` in `traefik.nix` throws at **evaluation** — `nix flake check` and CI
catch it, and it cannot be demoted to a warning. Seven checks; four are new:

| | Catches |
|---|---|
| (a) | a router that omits `entryPoints` (Traefik binds those to *every* entrypoint — measured) |
| (b) | `wanExposed` naming a router that does not exist |
| (c) | a router adding `wan` by hand |
| (d) | a rule whose `Host()` literal cannot be parsed |
| (e) | an `appApiHosts` router carrying `authelia` — **breaks every native client** |
| (f) | a routed hostname in none of the policy lists |
| (g) | a protected router *missing* `authelia` — **the fail-open direction** |

(g) is the dangerous one. Authelia's `default_policy = "deny"` does **not**
save you: the middleware is what consults Authelia at all, so without it the
request goes straight to the backend.

All three new branches were verified to fire by deliberately breaking the
config.

## What compensates for the missing forward-auth

Stated plainly, because these vhosts are genuinely less protected than the
rest:

1. **The service's own accounts.** Now the entire boundary. They must be
   strong — nothing in the repo can enforce this.
2. **`wan-ratelimit` / `wan-inflight`** — 50/s, sized for browsing.
3. **`wan-login-ratelimit`** — 1 per 10s, burst 5, on login paths only, via
   higher-priority `<name>-wan-login` routers. Browsing and authentication have
   opposite shapes; 50/s is 4.3 million password guesses a day.
4. **CrowdSec `clanarchy/app-api-auth-bf`** — 10× 401/403 in 5 minutes → ban at
   the packet layer.
5. **The services' own limiters** — Navidrome ships 5 attempts / 2 min;
   Audiobookshelf has failed-login backoff; **Nextcloud has a per-account
   throttle that is on by default, and it is the strongest of the three — but
   only if `trusted_proxies` names Traefik, otherwise it throttles the proxy.**
   **Komga has neither.**

### Residual exposure — the honest list

- **No second factor on five of the seven.** Authelia's 2FA and per-user
  regulation do not apply, because Authelia is never consulted. **`cwa` and
  `cloud` are the exceptions and only on the browser path**: both register an
  Authelia OIDC client with `two_factor`, so a browser login gets the full
  policy while the app protocols still reach the application directly. That is
  OIDC *instead of* the middleware — do not read it as forward-auth.
- **The login rate limiter does not cover Subsonic or Komga's HTTP Basic.**
  Those carry the credential on *every* request, so there is no distinct login
  path. CrowdSec's status-based scenario is the only control there.
- **Komga has no separate admin surface.** Administration is a role on an
  ordinary account at the same origin — no port or path to split off. The
  policy of keeping admin surfaces off public vhosts cannot be honoured here.
- **No geo-restriction.** Asked for, deliberately not implemented: Traefik has
  no native geo filter, and the only route is a Yaegi plugin fetched unpinned
  from `plugins.traefik.io` at Traefik's startup. `traefik.nix` rejects that
  pattern on stronger grounds than the thing it would defend against.
- **First-run windows.** Audiobookshelf's setup wizard hands root to whoever
  loads it first. Create admin accounts **immediately** after first deploy.
- Requests to the bare public IP still complete TLS and get
  `404 CN=TRAEFIK DEFAULT CERT` — existence disclosure, inherited from M18.

## The UDM-Pro checklist

None of this is declarative and Claude cannot apply it.

**Nothing to change for the reachability fix.** The WAN `:443` → `10.0.90.12:8443`
DNAT already exists and is proven working. Do **not** open `:80` — ACME is
DNS-01 and HTTP-01 never runs.

1. **DHCP reservation for CWA.** MAC `02:00:00:90:00:0d` → `10.0.90.21`. This
   is M16's old cloudflared pair, reused. The MAC is unchanged, so if that
   reservation was never deleted it is already correct. **Never** create a
   second reservation for `10.0.90.21` on a different MAC.
2. **Do not add an IPv6 forward.** There is no GUA anywhere on this path and no
   AAAA in the zone. A v6 path would bypass the DNAT and therefore the `wan`
   entrypoint entirely, and the CrowdSec bouncer has `nftables.ipv6.enabled =
   false` — the routes would be reachable *and* unbannable at once.
3. **Verify the reservation is inside the DHCP pool** (`10.0.90.6–.254`).
   UniFi accepts an address from the `.2–.5` range and then silently hands out
   an ordinary pool lease instead.

### VPN clients land on VLAN 70 and cannot reach VLAN 90 by default

**Measured 2026-09-19**, from a UniFi WireGuard client at `10.0.70.2`:

| Target | VLAN | Result |
|---|---|---|
| `10.0.5.3` (Technitium) | 5 | ✅ reachable — so DNS over the tunnel works |
| `10.0.50.10` (ernst) | 50 | ✅ reachable — so SSH over the tunnel works |
| `10.0.90.12` (Traefik) | **90** | ❌ **no route** |
| `10.0.90.29` (Karakeep) | 90 | ❌ no route |

So **every `*.goclan.org` name is unreachable while the VPN is up**, which is
the exact opposite of what a VPN is for and reads as a service outage rather
than a firewall policy. It is worse than it sounds, because the *public* path
is unavailable at the same time: a full-tunnel client egresses from the house's
own WAN address, so connecting to `78.94.91.74` is a NAT hairpin the UDM-Pro
does not perform. **Both paths fail at once, and neither failure names the
cause.**

The fix is one zone-based firewall policy, and it should be narrow:

> **Allow `VPN (70)` → `10.0.90.12:443/tcp`**

Traefik on 443 and nothing else — the same shape as the permanent
`Allow Traefik` policy that replaced L1/L2, and for the same reason: the VPN
needs the *proxy*, not the Services VLAN. Do not permit VLAN 70 → VLAN 90
wholesale; that would hand every tunnelled device the backends directly and
undo M5's backend-bypass hardening for exactly the clients most likely to be
someone else's laptop.

**This is not in the repo and cannot be.** It is listed here because the
symptom — "the VPN is up and nothing resolves to anything useful" — sends
people to DNS, to Traefik and to the container firewalls in that order, and it
is none of them.

#### CONFIGURED 2026-09-27 — `Allow VPN to Traefik`

The policy exists on the UDM-Pro and matches the recommendation above exactly:

| Field | Value |
|---|---|
| Name | `Allow VPN to Traefik` |
| Source zone | `VPN` — any address, any port |
| Destination zone | `Services` — **IP `10.0.90.12`**, port **HTTPS/443** |
| Action | Allow, `Auto Allow Return Traffic` on |
| Protocol | TCP, IPv4 only |
| Connection state / schedule | All / Always |

Recorded here because a router policy has no other home in this repo, and
because the *absence* of a record is what made the original trap expensive: the
next person to hit a VPN routing failure needs to know whether this rule is
supposed to exist before they go looking for why it does not work.

**IPv4 only, and that is consistent rather than an oversight.** There is no GUA
anywhere on this path and the CrowdSec bouncer runs with
`nftables.ipv6.enabled = false`; a v6 path would bypass the controls the v4 one
carries. Same reasoning as the no-AAAA-records decision in the WAN ledger row.

**Verification still owed:** an end-to-end connection from a tunnelled client
through Traefik to a backend. The policy is configured and correctly shaped;
nobody has yet watched a packet complete the trip. The cheapest proof is
opening `audiobookshelf.goclan.org` in the phone app with the VPN up — if that
works, every other VLAN 90 name does too, since they all terminate on the same
Traefik address and port.

### `on_boot.d`

**No new entries.** Nothing added here needs one — the DNAT and the DHCP
reservation are both UniFi-managed configuration that survives firmware
upgrades. Only hand-written `iptables`/`ip` commands need `on_boot.d`, and this
change adds none. Recorded so nobody adds one defensively.

## DNS — BOTH halves, and forgetting either one has now bitten twice

Split horizon means **two** records per service, in two different places, and
neither is created by this repo. They fail in opposite directions:

| Missing | Symptom |
|---|---|
| Public A record at Cloudflare | NXDOMAIN from outside. Service works perfectly on the LAN. *(This is what kept Audiobookshelf unreachable on 5G.)* |
| Internal record in Technitium | the LAN resolver **recurses to the public view**, gets the WAN IP, and the request hairpins at the UDM-Pro — which does not work here, so it **hangs**. Not NXDOMAIN, not refused: a timeout that looks like a dead backend. *(This is what made Navidrome unreachable from the LAN while its router was working fine.)* |

The second is the nastier of the two, because a name that resolves feels like a
name that is configured.

### Internal — Technitium (10.0.5.3), every service

One A record per hostname → **`10.0.90.12`** (Traefik). Every `*.goclan.org`
service name needs one, exposed externally or not. The established shape is a
small **zone per service name** with an `@ A` record, matching the existing
entries.

#### FLUSH BEFORE YOU CONCLUDE ANYTHING

A lookup made *before* the zone existed leaves a cached **NXDOMAIN**, and the
zone's SOA minimum is **900 s** — so a correct record can keep failing for up
to fifteen minutes and look like a broken zone. This has already burned one
debugging round here, and it is the same mechanism `traefik.nix` documents at
length for ACME, where a premature query poisoned a public resolver for thirty
minutes.

Two caches, and clearing one does not clear the other:

```bash
resolvectl flush-caches          # systemd-resolved, on the client
```
```
chrome://net-internals/#dns  →  Clear host cache      # Chrome's own
```

Then verify against Technitium directly before believing anything downstream:

```bash
dig +short @10.0.5.3 <name>.goclan.org     # must answer 10.0.90.12
dig +short <name>.goclan.org               # your resolver, post-flush
```

If the first answers and the second does not, it is cache — not config.

### Public — Cloudflare, only the externally reachable set

A records only, **DNS-only (grey cloud)**, all → `78.94.91.74`:

```
audiobookshelf   auth   chat   cloud   cwa   ha   home   jellyfin   jellyseerr   karakeep   komga   miniflux   navidrome   photos
```

Every internal name is now also a public one. `miniflux` was the sole exception
for a day — see its entry above and ledger row L18.

**This list was wrong until 2026-09-17** and is worth a note rather than a
silent fix: it named nine hosts and omitted `chat` (M19) and `ha` (M24), both
of which have been in `wanExposed` since their milestones landed. A name in
`wanExposed` with no public record is inert — which is exactly how
Audiobookshelf failed once — so an *under*-stated list here is the benign
direction, but it still means this page cannot be used to audit the external
surface. The authority is `wanExposed` in
`machines/ernst/containers/traefik.nix`; this list is a copy and should be
diffed against it whenever either changes.

Add each one only *after* that service's admin credential is set — see the
credential table above. `photos` is the strictest case of that rule and the
reason it is worth stating as a rule at all: see step 1c.

**Never add AAAA.** Nothing on the path has a global IPv6 address. An AAAA
record is the fastest way to reproduce the outage this work started from.

## When ONE name times out from ONE device, suspect the client

**Measured 2026-09-20.** An Android phone could load `cwa.goclan.org` but
`auth.goclan.org` timed out — on wifi *and* on 5G, and in a private tab.

Everything server-side was innocent and checking it took time worth saving:

- Traefik's access log showed **the phone's requests never arrived** — the only
  external hits on that name were the operator's own `curl` tests.
- Internal DNS answers `10.0.90.12` for **every** name, so no split-horizon
  record was sending it elsewhere.
- Traefik has **no QUIC listener**, ruling out a genuine HTTP/3 path.

**Rebooting the phone fixed it.** The signature — one ORIGIN failing while
others on the same address and port succeed, surviving both a network change
and a private tab — is per-origin state cached in the client: a stale
`Alt-Svc`/HTTP-3 hint, or a pinned DNS answer the OS was holding.

**So when one name fails from one device and the same name works from
elsewhere, stop looking at the server.** Try a different browser, then reboot
the device, before touching DNS, Traefik or the firewall.

## When EVERY public name stops answering at once, suspect CrowdSec first

**Measured 2026-09-20.** All eight public hostnames stopped answering from
outside the house, simultaneously, from two different networks. It looked like
a total ingress outage. It was a four-hour ban on the operator's own IP.

### What it looks like

| Symptom | Reading |
|---|---|
| Every public name times out, not just one | A per-SOURCE control, not a per-service fault |
| Internal paths all fine | Nothing wrong with Traefik or any backend |
| ZeroTier still works | The house has power and internet |
| Even ICMP to the WAN IP fails | Looks like the line is down — it is not, the UDM-Pro simply drops WAN ping |

**The tell is in a packet capture and nowhere else.** On `br0`:

```
92.208.144.213.44940 > 10.0.90.12.8443: [S]   ← your SYN arrives, retried 4×
                                              ← no SYN-ACK, ever
10.0.90.12.8443 > 45.143.4.41.959:    [S.]    ← Traefik answering OTHER hosts
10.0.90.12.8443 > 185.136.206.72:     [S.]       in the same second
```

Traefik answering strangers while silently dropping you is the signature of a
bouncer. A routing or DNAT fault drops everyone equally.

### Diagnosis and fix

```bash
ssh root@10.0.50.10 'nixos-container run traefik -- cscli decisions list'
ssh root@10.0.50.10 'nixos-container run traefik -- cscli decisions delete --ip <your.public.ip>'
```

`curl -s ifconfig.me` from the affected machine gives the address to look for.

### What set it off, which is the part worth learning

`clanarchy/app-api-auth-bf` — the custom scenario guarding `appApiHosts`
credential endpoints — counted **eleven events** and banned for four hours. The
events were **diagnostics**: a sweep of eight hostnames in quick succession from
one address, plus repeated retries while a DNS record was briefly wrong. To a
brute-force scenario that is indistinguishable from credential probing, because
it *is* the same shape.

**So the rule is: do not debug ingress with rapid multi-host sweeps from
outside.** Check one name, then check `cscli decisions list` before checking a
second. The control cannot tell an operator from an attacker, and it is not
supposed to.

### It is L14's lesson in a third costume

Ledger row L14 records that a per-source control keyed on an address you also
use will eventually be keyed on *you*. Nextcloud's brute-force throttle needed
`trusted_proxies` or one attacker would lock out the household; Home Assistant's
`ip_ban` needed the same. This is the third instance and the first where the
locked-out party was the operator mid-deploy.

**Deliberately NOT fixed by whitelisting.** A permanent allow for a residential
dynamic address is a rule that is wrong within a week and silently becomes an
allow for whoever holds the address next. The ban is four hours and the fix is
one command; the knowledge of where to look is the durable part, which is why
it is written here rather than engineered away.

## Post-deploy checklist

Ordered — several steps depend on the one before.

### 1. Immediately after the first deploy

```bash
zfs set com.sun:auto-snapshot=true zdata/state
```

**`zdata/state` currently has no ZFS snapshots at all.** `disko.nix` declares
the property but disko does not apply properties to datasets on an existing
pool; only `zdata/audiobooks` and `zdata/roms` carry it on the live pool. Until
this runs, Navidrome's own SQLite backup is the *only* protection for its
database, not a supplement to one. This affects every service's state on ernst,
not just Navidrome.

Then, **before a public A record exists for any of these names**, deal with
each service's initial credential. The three are NOT the same shape, and
treating them as one is how the wrong one gets left open:

| Service | Initial state | What "unauthenticated" means |
|---|---|---|
| Komga | no account at all | first visitor is offered **Create the first user**, and it is an admin |
| Navidrome | no account at all | first visitor gets the **create-admin** form; the API advertises `firstTime: true` to anyone who asks |
| **CWA** | **`admin` / `admin123` already exists** | **not a wizard — a DEFAULT CREDENTIAL.** `cps/constants.py:132` sets `DEFAULT_PASSWORD = "admin123"` and `cps/ub.py:1175` creates the account automatically |

CWA is the dangerous one, because there is no window that closes by itself.
Komga and Navidrome are unowned until someone claims them; CWA is owned from
first boot by a password that is in the source code and in every guide on the
internet. **Change it before `cwa.goclan.org` resolves publicly**, not after.

The ordering rule that follows: add the public A record for a service only
*after* its admin credential is set. `komga` and `cwa` deliberately have no
public record yet for exactly this reason.

### 1d. Home Assistant (M24) — a wizard, and nothing closes it but you

Home Assistant is the fifth shape in that table, and it is **Komga's shape, not
Immich's**: there is no flag in the repo holding the door shut.

| Service | Initial state | What "unauthenticated" means |
|---|---|---|
| **Home Assistant** | no account at all | the first visitor gets the **onboarding wizard** and becomes the **owner** — the account that can add users, install integrations, and read every secret the hub holds |

So the ordering rule at the top of this section is not advice here, it is the
control:

1. `clan machines update ernst`.
2. **On the LAN**, open `https://ha.goclan.org` and complete onboarding. Create
   the owner account with a strong password.
3. **Enrol TOTP immediately** — Settings -> People -> *(the owner)* ->
   Multi-factor authentication -> Authenticator app. This is the step with no
   substitute: there is no Authelia behind this name and no OIDC either, so
   until it is done the hub is one password away from anyone who finds the
   hostname.
4. Add the ZHA integration. Adapter type is **EZSP** (Silicon Labs EmberZNet) —
   the ZBT-2 is an EFR32MG24.

   **Do not pick a port from the dropdown.** HA enumerates it from
   `/sys/class/tty/`, which shows `ttyACM0` and `ttyACM1` inside the container
   — but those nodes **do not exist** in there, because only the two udev
   aliases are bind-mounted. Both entries are labelled identically as *ZBT-2*
   (the two radios share a vendor and product ID), and both fail to open.
   Choose **Enter manually** and type:

   ```
   /dev/zigbee-coordinator
   ```

   That alias is pinned to serial `1CDBD45E613C` by udev, so it follows that
   specific dongle whatever `ttyACM` number the kernel gave it. The ZBT-2 runs
   at **460800** baud — if the form pre-fills 115200, change it.

   Then form the Zigbee network.
5. **Only then** create the public A record for `ha.goclan.org`.

Step 5 last, for the same reason `komga` and `cwa` still have no public record.

### 1c. Immich (M22) — a first-run window closed by a flag, not by hurrying

Immich is the fourth shape in that table, and the only one where the repo holds
a switch:

| Service | Initial state | What "unauthenticated" means |
|---|---|---|
| **Immich** | no account, **and signup disabled** | `/auth/admin-sign-up` is **off** until `adminSetupOpen` is flipped, so there is no window to lose a race in |

`containers/immich.nix` ships `adminSetupOpen = false` → `IMMICH_ALLOW_SETUP=false`.
Opening it is a deploy, not a restart. In order:

1. Edit `adminSetupOpen = true` in `machines/ernst/containers/immich.nix`,
   `clan machines update ernst`.
2. On the LAN, open `https://photos.goclan.org` and create the **admin**
   account (lgo). Then create **sgo** from the admin's user-management page —
   Immich's signup endpoint only ever creates the *first* account, so every
   later user is made by an admin and there is no second window.
3. Set `adminSetupOpen = false` again, `clan machines update ernst`. Confirm
   the signup endpoint is gone before continuing.
4. **Only now** add the public `photos` A record.

Steps 3 and 4 are independently sufficient, which is why both are here. Immich
additionally refuses a second signup once an admin exists, so after step 2 all
three controls are redundant — which is exactly when nobody is watching.

**Then set strong passwords on both accounts.** They are about to become
internet-reachable single-factor logins, and unlike the other five names on
that list, this one also serves anonymous shared-album URLs by design.

### 1b. If a Navidrome scan ever fails, it poisons its own scan state

Worth knowing before you need it, because it happened on the first deploy and
the symptom is silence.

A scan that fails **per file** — bad permissions, an unreadable `/tmp`, a
missing codec — still records the folders as processed. The scan "Completes",
the unit stays `active`, the exit status is clean, and every subsequent
incremental scan correctly sees no mtime change and skips everything:

```
Scanner: Starting scan fullScan=false
Scanner: Finished scanning all libraries duration=10.1ms
```

Fixing the underlying cause is **not enough**. Restarting is not enough. The
library stays empty until something forces a full rescan.

The tell is `audioCount` non-zero with `tracksImported=0` on the *original*
failing run. Note that plain `journalctl -u navidrome | grep tracksImported`
replays the whole history and will show you those old lines forever — use
`--since` or you will diagnose a fixed problem:

```bash
nixos-container run arr -- journalctl -u navidrome --since '10 min ago' \
  --no-pager | grep tracksImported
```

Recovery, non-destructive — do **not** delete the database:

```bash
nixos-container run arr -- systemctl stop navidrome

nixos-container run arr -- systemd-run --quiet --wait --collect --pipe \
  -p User=navidrome -p Group=media -p PrivateTmp=yes \
  <navidrome>/bin/navidrome scan --full \
    --configfile <the unit's --configfile path> \
    --datafolder /var/lib/navidrome --nobanner

nixos-container run arr -- systemctl start navidrome
```

Three things about that invocation are load-bearing:

- **`--datafolder /var/lib/navidrome` is required.** `DataFolder` is
  deliberately unset in the Nix config (it defaults to the module's
  WorkingDirectory, which the bind mount puts on zdata). The CLI does not
  inherit that default — it falls back to `.` — so without this flag the scan
  builds a *different, empty* database in the current directory and reports
  success.
- **`-p User=navidrome -p Group=media`.** Running it as root leaves
  root-owned WAL/journal files in a 0700 directory the service cannot then
  write.
- **`-p PrivateTmp=yes`.** The unit has it for the taglib reason above; the
  CLI needs it for the same reason, and does not get it from the unit.

Expect `tracksImported` to equal `audioCount` for every folder.

### 2. Navidrome users

```bash
nixos-container run arr -- navidrome user create <name>
```

Or through the web UI as admin: **Settings → Users → Add**. Navidrome has no
declarative user database; accounts are DB rows.

### 3. The Opus 96k mobile profile — a UI step, and it cannot be otherwise

Transcoding profiles are **database rows**, not configuration. A fresh 0.63.2
DB ships four seeded rows (`mp3 192`, `opus 128`, `aac 256`, `flac`), and
`player.transcoding_id` / `player.max_bit_rate` are written when a client first
connects.

1. Connect the phone once (Tempo → log in → play anything). This creates the
   player row.
2. Navidrome → **Settings → Players** → pick the phone.
3. Set **Transcoding** = `opus audio`, **Max bitrate** = `96`.
4. Leave every LAN player untouched — no assignment means no transcoding, which
   is the desired default.

**Since 0.61 transcoding is server-managed.** Clients no longer negotiate
format. If a client-side "audio quality" setting appears to do nothing, this is
why.

### 4. CWA: OIDC on the web UI

CWA has no config file and no OAuth environment variables — verified by
grepping every `os.environ` read in the v4.0.6 source, where the only
OAuth-related variable is `OAUTH_SSL_STRICT`. This is typed in once.

```bash
clan vars get ernst authelia-oidc-cwa/cwa-client-secret
```

#### Finding the settings — THERE IS NO "OAuth" SECTION

This cost several rounds of looking, so it is written down precisely.

Go to **Admin → Edit Basic Configuration**. The OAuth fields are **not** a
section of their own and are **not** visible when the page loads. They are a
collapsed block under **Feature Configuration**, revealed only by changing one
dropdown:

```
Server Configuration
Logfile Configuration
Feature Configuration
  … uploads, anonymous browsing, public registration
  … Kobo sync, Goodreads, Hardcover
  … Allow Reverse Proxy Authentication
  … Auto-create users from reverse proxy    ← last thing before it
  ▼ Login type            ← SET THIS to "Use OAuth (requires HTTPS)"
  ▼ OAuth provider fields ← appear only once that is selected
External binaries
Security Settings
```

**The decoy:** a panel headed **"OAuth & API Integrations"** exists, contains
one "Hardcover API Token" field, and is *not this*. It lives in
`user_edit.html` — **Admin → Users → edit a user** — and is a per-user metadata
token. Sharing a word with what you want is the whole of its relevance.

If the Login type dropdown is genuinely absent rather than merely scrolled
past, the template gates it on `feature_support['oauth']`, which is set by
`from . import oauth_bb` succeeding — and the failure is logged at **debug**
level, so an INFO-level log shows nothing. Check it directly:

```bash
podman exec cwa sh -c 'cd /app/calibre-web-automated && python3 -c "from cps import oauth_bb"'
```

Silence means the section is there and you have not scrolled far enough.

#### The fields

| Field | Value |
|---|---|
| Login type | **Use OAuth (requires HTTPS)** |
| Metadata URL (auto-discovery) | `https://auth.goclan.org/.well-known/openid-configuration` |
| Use Manual Endpoint URLs | leave **unchecked** — auto-discovery fills the rest |
| Client ID | `cwa` |
| Client secret | the value from `clan vars get` |
| OAuth redirect host | `https://cwa.goclan.org` |
| Admin group name | `admins` |

**"requires HTTPS" is satisfied** even though Traefik speaks plain HTTP to the
container: CWA runs `ProxyFix` with `x_proto` and logs
`ProxyFix configured to trust 1 proxy(ies)` at startup, so `X-Forwarded-Proto`
from Traefik is honoured. Do **not** set `TRUSTED_PROXY_COUNT` — the default of
1 is exactly right, because nothing sits in front of Traefik.

**The admin group name is not optional here.** Security Settings ships with
*"Enable OAuth Group-Based Admin Role Management"* **ticked**, which means the
OIDC group claim decides admin rights on every login. Left empty with that box
ticked, an OIDC login can revoke your own admin. `admins` matches the group
`authelia.nix` puts lgo and go in.

**Leave "Disable Standard Login" OFF** until a full OIDC round-trip has
succeeded. Its own help text says so, and the recovery from getting it wrong is
editing `config_login_type` back to `0` in `/srv/state/cwa/config/app.db` by
hand.

**The redirect host is not optional.** Left empty, CWA takes a fallback branch
that omits `redirect_url` and builds the callback from the request, which
behind a proxy produces an `http://` URI Authelia refuses. The expected
callback is `https://cwa.goclan.org/login/generic/authorized`.

A mismatch shows up as `invalid_client` **at the portal**, not as a CWA error.

### 5. CWA: KOReader sync

**Default is off at 4.0.6** — `scripts/cwa_schema.sql` declares
`koreader_sync_enabled SMALLINT DEFAULT 0 NOT NULL`, and the settings helper
reads that column and nothing else, failing closed. The README's "enabled by
default" is stale. There is **no environment variable**; it is a UI toggle.

**CWA Settings → Enable KOReader Sync (CWA Plugin)**

Upstream's own warning, logged when you enable it:

> KOReader sync enabled: checksum backfill runs at startup and may temporarily
> lock `metadata.db`. Disable and restart the container to stop a running
> backfill.

**Enable it now, while the library is empty.** The backfill cost scales with
the library, so doing this before the library fills is nearly free; doing it
afterwards means a slow first start with the web UI blocking on `metadata.db`.

> **This step is already done, and the library is no longer empty.** KOReader
> sync is on, and the 4472-book import on 2026-09-17 took the backfill with it:
> 5268 format rows processed in under a minute, 5195 queued, 0 failed, 73
> skipped. The 73 are dangling `data` rows whose files were already missing on
> the old Arch server — not import damage. Kept as written because the toggle is
> still a manual step on any rebuild from scratch, and the warning above is the
> reason to do it first.

Confirm the plugin page serves:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://cwa.goclan.org/kosync
```

KOReader plugin install path — copy the downloaded `cwasync.koplugin` to:

```
<KOReader>/plugins/cwasync.koplugin/
```

On a Kobo that is `/mnt/onboard/.adds/koreader/plugins/`. Restart KOReader,
then **Tools → CWA Sync** → server `https://cwa.goclan.org`, and log in with
the CWA account.

### 6. Rotating the Navidrome metrics password

Two containers share it. Restarting only one leaves Prometheus scraping with
the old password and the job reporting `up=0` with a 401 — which looks like
Navidrome being down rather than a half-finished rotation.

```bash
clan vars generate ernst
systemctl restart navidrome-secrets container@arr
systemctl restart monitoring-secrets container@monitoring
```

## Verification — from mobile data, WiFi off

The whole point is the external path, so test it externally. Run these on the
FP5 (Termux) or on `miralda` tethered to 5G.

### Per service, both stacks separately

```bash
# bash: Termux, or `bash` first on a laptop
for h in jellyfin audiobookshelf komga navidrome cwa; do
  echo "== $h"
  dig +short $h.goclan.org @1.1.1.1
  curl -4 -sS -o /dev/null -w '  v4: %{http_code} verify=%{ssl_verify_result} t=%{time_total}\n' \
    https://$h.goclan.org/
  curl -6 -sS -o /dev/null -w '  v6: %{http_code}\n' https://$h.goclan.org/ 2>&1 | tail -1
done
```

- **v4 must return 200 or 302 with `verify=0`.**
- **v6 must fail** — there is no AAAA. A v6 *success* means someone added one;
  remove it.
- `verify=0` is the full-chain check. Mobile apps are stricter than desktop
  browsers, which cache intermediates.

### The negative control — prove `wan` is still fail-closed

```bash
curl -sS -o /dev/null -w 'sonarr from outside: %{http_code}\n' \
  --resolve sonarr.goclan.org:443:78.94.91.74 https://sonarr.goclan.org/
```

**Must be 404**, not 302 and not 200. 404 means Traefik has no router for that
name on `wan` — not there, rather than refused.

`sonarr` replaces `jellyfin`, which M18 used as this control until this change
exposed it. `sonarr` is strictly better: it carries forward-auth, so a leak
would be caught twice.

### Never test a backend directly — it hangs, and that is correct

```bash
curl http://10.0.90.21:8083/     # CWA   — HANGS
curl http://10.0.90.13:25600/    # Komga — HANGS
```

Every backend's own netns firewall accepts its port from `10.0.90.12`
(Traefik) and nothing else, with policy `DROP` — so a probe from ernst itself
(VLAN 50) or from a laptop times out rather than being refused. That is the
backend-bypass hardening working, not a broken service.

`traefik.nix` states this for the pre-existing backends under "DEBUGGING
CONSEQUENCE"; it applies identically to everything added since. **Always test
through Traefik**:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://cwa.goclan.org/
```

To reach a backend directly for debugging, go in via loopback, which is always
trusted:

```bash
nixos-container run arr -- curl -sS localhost:25600/     # Komga
podman exec cwa curl -sS localhost:8083/                 # CWA
```

### Failure-mode key

| Symptom | Cause |
|---|---|
| `NXDOMAIN` | missing public A record |
| a **backend address** hangs | expected — see above, test through Traefik |
| connection **refused** | reached the house, no listener — check the DNAT |
| connection **times out** | firewall drop, or PMTUD blackhole |
| TLS **hangs** after ClientHello | MTU/PMTUD — verify ICMPv6 "Packet Too Big" is not dropped |
| `404` with a valid cert | correct for an unexposed name; a bug for an exposed one — check `wanExposed` |
| `302` to `auth.goclan.org` on an app-API host | the forward-auth regression check (e) exists to prevent |

### Native apps

| Service | Android client | Check |
|---|---|---|
| Jellyfin | Jellyfin | login, then a video **plays** |
| Audiobookshelf | Audiobookshelf | login, playback, **progress syncs back** |
| Komga | Komelia | login, library list, a page **renders** |
| Navidrome | **Tempo** | login, a track **plays** |
| CWA | KOReader + `cwasync.koplugin` | login, open a book, progress round-trips |

Also: Mihon → Extensions → Komga; and an OPDS reader against
`https://cwa.goclan.org/opds`.

**Komga per-user access control must survive exposure.** Log in through the
*external* name as a restricted (kids') account and confirm the library list is
short and age filtering still applies. Komga enforces this inside the
application on every API and OPDS path, keyed on the authenticated principal —
not on which vhost the request arrived through — so it should hold. Verify it
anyway; it is the one check that must not be assumed.

### Prove Navidrome is actually transcoding

Not just that it plays — that the mobile profile *bit*.

```bash
# On ernst, watch for the ffmpeg invocation while the phone plays a track:
nixos-container run arr -- journalctl -u navidrome -f | grep -i transcod
```

Expect a line naming the opus profile and `-b:a 96k`. Cross-check in
**Settings → Players** that the phone's row shows the assignment. A LAN client
playing the same track must produce **no** ffmpeg line at all.

## What could not be verified statically

- **The UDM-Pro forward.** `10.0.90.12:8443` is unreachable from a consumer
  VLAN (the ZBF rule permits `:443` only) and hairpin NAT to the public IP
  times out from inside. Relies on M18's 2026-09-07 measurement from 5G.
- **~~Everything about CWA's runtime.~~ PARTLY SETTLED 2026-09-17.** This said
  "no instance has ever run here"; one has since 2026-09-08, and the 4472-book
  import exercised it. Now measured on the running system: the KOReader backfill
  (5268 rows, under a minute), a **schema-25 Calibre database migrating cleanly
  under 4.0.6** — the case `containers/cwa.nix` argued would never arise here —
  `/` answering 302 and `/opds` answering 401 through Traefik unauthenticated.
  **The OIDC behaviour above is still source-read, not exercised**: nobody has
  logged in through Authelia against this instance, so the redirect-host and
  `client_secret_*` traps below remain untested here rather than disproven.
- **Komga and Navidrome have never started on ernst.** In particular the
  `PrivateUsers = true` that both upstream modules set, combined with
  `Group = media`, is expected to work — the unit's primary GID is what gets
  mapped — but it is nested inside an nspawn container and is untested.
  If either fails to read the library, that is the first thing to check:
  `nixos-container run arr -- systemctl status komga navidrome`.
- **The Opus 96k profile end to end.** It cannot exist until a player row does.
- **Whether the served chain includes the LE intermediate.** `curl` verifies
  clean from `miralda`, but that machine may have it cached. The mobile test
  above settles it.
