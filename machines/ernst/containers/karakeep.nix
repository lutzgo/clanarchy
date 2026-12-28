# machines/ernst/containers/karakeep.nix
#
# Karakeep — bookmarks, full-page archives and search over both.  The KEEP half
# of M27's reading stack (see docs/history.md); containers/miniflux.nix is the
# intake half.  An nspawn container on VLAN 90 serving `karakeep.goclan.org`
# through Traefik on BOTH entrypoints, with Authelia as its sole identity
# provider and ernst's own inference server doing the tagging.
#
# ── IT HAS AN INBOUND API CLIENT THIS FILE DOES NOT DECLARE ─────────────────
#
#   Miniflux's own Karakeep integration POSTs saved entries to
#   /api/v1/bookmarks through Traefik, with its own API key, tagged
#   `miniflux, new`.  It is a per-user setting in MINIFLUX's database and is
#   therefore unreachable from Nix — so nothing here changes for it, and no
#   firewall rule is needed, because it arrives through 10.0.90.12 like every
#   other client.  Recorded so that a `miniflux` tag showing up in this
#   service's data has a traceable origin.  docs/guides/reading-stack.md.
#
# ── WHAT THIS REPLACES: A SERVER THAT NEVER EXISTED ─────────────────────────
#
#   modules/users/lgo/browsers.nix has carried a Linkwarden
#   extension ID marked "⚠ spec-provided, unverified" since the browser stack
#   was written, next to a Vimium keybinding whose target is the literal string
#   YOUR_LINKWARDEN_INSTANCE, next to a comment doubting whether the Firefox
#   add-on it names exists.  There has never been a Linkwarden anywhere in this
#   fleet.  M27 resolves that by deleting those lines rather than by finally
#   standing up the server they point at — Karakeep takes the role, and this is
#   the instance the extensions are configured against.
#
# ── IT IS ALSO THE FLOCCUS BACKEND, WHICH IS WHY THE STACK IS ONE MILESTONE ─
#
#   Floccus (the browser bookmark-sync add-on, installed declaratively on
#   miralda and jens — see service-modules/software.nix and browsers.nix) gained
#   a native Karakeep adapter in 5.10.  So the browsers' own bookmark trees and
#   the archived copies land in ONE database with one search over them, instead
#   of in a bookmark sync server and an archive that know nothing about each
#   other.  Nextcloud Bookmarks and a WebDAV XBEL blob were the alternatives;
#   both would have added a second store for the same nouns.
#
# ── WHY THE nspawn TIER ─────────────────────────────────────────────────────
#
#   `services.karakeep` is a first-class NixOS module at this pin, and it is
#   not a thin wrapper: it builds four units (init, workers, web, browser) and
#   pulls in Meilisearch.  The podman tier on this host exists for upstreams
#   that ship only an OCI image — Karakeep publishes one, but nixpkgs packages
#   the application itself, and an available module beats an available image.
#   containers/nextcloud.nix argues the tier question at length.
#
# ── NO forward-auth ON THIS HOSTNAME ────────────────────────────────────────
#
#   `karakeep.goclan.org` is in `appApiHosts` (containers/ingress-policy.nix),
#   and unusually for that list the clients that fail the 302 test are ones
#   THIS REPO INSTALLS:
#
#     * the Karakeep browser extension on all four of lgo's browsers, which
#       posts to /api/v1/bookmarks with a bearer token;
#     * the Floccus adapter, same token, no cookie jar and no UI;
#     * the mobile apps, same again.
#
#   So the vhost is answered by Karakeep, not by Authelia, and the BROWSER path
#   gets its second factor from Authelia's OIDC provider instead — Nextcloud's
#   and CWA's arrangement (OIDC INSTEAD OF the middleware), not Grafana's
#   (OIDC AS WELL AS it).
#
# ── IT IS ON THE INTERNET, AND MINIFLUX IS NOT ──────────────────────────────
#
#   `wanExposed` in containers/traefik.nix names this router and not the feed
#   reader's, which is a deliberate asymmetry rather than an oversight.
#   Bookmark sync is the half of this stack that has to work from somewhere
#   that is not the house: miralda and jens are laptops, and a Floccus that
#   only syncs on the home LAN silently diverges the moment either one leaves.
#   Reading feeds can wait for the LAN.  Ledger row L17 in docs/ledger.md
#   records the exposure.
#
#   The compensating controls `appApiHosts` demands, in order: Karakeep's own
#   accounts with password auth DISABLED entirely (see below), `wan-ratelimit`
#   + `wan-inflight`, `wan-login-ratelimit` on the credential path, and
#   CrowdSec reading Traefik's access log.
#
# ── NO LOCAL PASSWORD AT ALL ────────────────────────────────────────────────
#
#   `DISABLE_PASSWORD_AUTH` below means Authelia is the only way in, which is
#   the same call containers/miniflux.nix makes and the opposite of
#   Home Assistant's.  The reason is the one service-modules/haos.md implies:
#   nothing in the house depends on this service, so "fix Authelia" is an
#   acceptable recovery path, and it is a much better answer than a second
#   credential store reachable from the internet.
#
#   `DISABLE_SIGNUPS` gates OAuth account creation as well as the password form
#   — measured 2026-09-19, not assumed.  It is "true", which means ADDING A
#   PERSON HERE IS A TWO-DEPLOY OPERATION and there is no other route: no
#   password form, no admin invite, no CLI.  See the long note at the setting.
#
# ── THE SECOND LEG, AND WHY IT COSTS NO VRAM ────────────────────────────────
#
#   Karakeep auto-tags and summarises every saved page.  It does that against
#   ernst's OWN inference server over a point-to-point /128 veth (`ai0`,
#   fdca:fe92::), exactly the mechanism service-modules/local-ai.nix built for
#   the monitoring container and Open WebUI — a socket on the host end, ONE
#   firewall accept for the container end, and no VLAN exposure whatsoever.
#
#   NOTE THE MODEL CHOICE.  Both `INFERENCE_TEXT_MODEL` and
#   `INFERENCE_IMAGE_MODEL` name `qwen3.6-35b-a3b`, the model llama-swap ALREADY
#   has resident — declared in clan.nix's `roles.models`.  llama-swap runs its
#   LLMs in an exclusive group, so naming any other model here would EVICT the
#   resident one on every bookmark and stall lgo's coding agent on the next
#   keystroke.  Reusing it costs nothing: no eviction, no second set of weights,
#   no VRAM.
#
#   THE IMAGE MODEL USED TO BE THE EXCEPTION, AND M29c REMOVED THE EXCEPTION.
#   Until 2026-09-25 this was `qwen2.5-vl-7b` — a different model in that same
#   exclusive group — so saving an IMAGE bookmark evicted the text model and the
#   next agent request paid a reload.  That was accepted because image bookmarks
#   are rare, and priced here rather than discovered.
#
#   It is not a trade any more: the resident model is multimodal, so one name
#   goes in both slots and there is no second model to swap to.  What has NOT
#   changed is why either slot is set at all — karakeep's default is
#   `gpt-4o-mini`, a model that does not exist here, so leaving it unset is a
#   request that fails with a name nothing on this host has ever served.  M19's
#   restart-loop lesson, in miniature.
#
# ── uid 3038, AND IT IS LOAD-BEARING ────────────────────────────────────────
#
#   The nixpkgs module creates `karakeep` with `isSystemUser = true` and no
#   uid, and nspawn passes ids through UNMAPPED — so whatever the container's
#   useradd happens to pick is the number that ends up on every archived page
#   on zdata.  Adding an unrelated user to this container could otherwise
#   change the owner of the whole archive.  Its OWN group, not `media`: this
#   service hardlinks nothing and never touches /srv/media.
#
# ── NO NEW DATASET, AND MEILISEARCH IS DELIBERATELY NOT ON ZDATA ────────────
#
#   DATA_DIR (the SQLite database and the archived assets) is bound to
#   /srv/state/karakeep — `zdata/state`, 128K, `com.sun:auto-snapshot=true`.
#   The snapshot property is the part that matters, for the reason
#   machines/ernst/disko.nix gives about Nextcloud: IT IS DELETED FROM BY
#   PEOPLE, and a crawled copy of a page that has since gone dark is not
#   re-acquirable from anywhere.
#
#   THE ARCHIVE IS 0700, AND THE LINE THAT ACHIEVES THAT IS NOT THE OBVIOUS
#   ONE.  `karakeep-dirs` creates it with `install -d -m 0700` and systemd
#   overwrites that from `StateDirectory=` on every start — measured at 0755 on
#   the first deploy.  See the `StateDirectoryMode` block in the container
#   config; it matters here because ernst carries a passwordless autologin
#   account on the television.
#
#   MEILISEARCH'S INDEX STAYS ON THE CONTAINER ROOTFS, and that is a decision
#   rather than an omission.  The nixpkgs meilisearch module runs under
#   `DynamicUser` with `StateDirectory = meilisearch`, so binding it out would
#   put a systemd-allocated uid — a number nobody chose and nothing records —
#   on zdata, which is precisely what the uid table in
#   machines/ernst/networking.nix exists to prevent.  The index is DERIVED
#   data: it is rebuilt from the SQLite database by Karakeep's own reindex
#   action (Settings → Search → "Reindex all bookmarks", or
#   `karakeep-cli` against the API).  Losing it costs a rebuild, not data.
#   The rootfs under /var/lib/nixos-containers IS persisted by
#   machines/ernst/configuration.nix, so this survives an ordinary reboot too.
{
  config,
  pkgs,
  lib,
  ...
}: let
  ##############################################################################
  # Identity.
  ##############################################################################
  # From machines/ernst/allocations.nix.  See the header
  # for why pinning it is load-bearing rather than hygiene.
  karakeepUid = 3038;
  karakeepGid = 3038;

  ##############################################################################
  # Peers, ports and paths.
  ##############################################################################

  # The one VLAN-90 peer allowed to reach the web surface.  Every client — a
  # browser, the extensions, Floccus, the phone apps — arrives through it.
  # M5's backend-bypass hardening, mechanism (a).
  traefikAddr = "10.0.90.12";

  # The service index (M26), which fetches the bookmark counts with an API key.
  # Tagged with this name in every container that carries a widget so one grep
  # finds them all.
  dashboardAddr = "10.0.90.13";

  karakeepAddr = "10.0.90.29";
  karakeepPort = 3000;

  baseDomain = "goclan.org";
  hostName = "karakeep.${baseDomain}";

  # ── The inference leg ─────────────────────────────────────────────────────
  #
  # Declared as a peer in clan.nix's `@clanarchy/local-ai` instance
  # (`roles.inference.…exposeOn` — this note said `roles.ollama` and that role
  # is the legacy miralda-only one), which is what puts a socket on the host end and
  # one accept rule in ernst's own firewall.  ALL THREE PARTS ARE REQUIRED and
  # each fails silently on its own — see the long note on that option in
  # service-modules/local-ai.nix.  This file supplies the third: the consumer
  # pointed at the address rather than at localhost.
  #
  # RENAMED FROM `ai0` BY M29, and this container is why it had to be.  The
  # name is host-global (nspawn's --network-veth-extra uses one name for both
  # ends), Open WebUI had already claimed `ai0`, and from this milestone's
  # deploy Open WebUI silently lost its leg — see the long note at the `aiVeth`
  # binding in service-modules/local-ai.nix for the measurement.  The number
  # now tracks the ULA: fe92 -> ai2.
  aiVeth = "ai2";
  aiHost = "fdca:fe92::1";
  aiCont = "fdca:fe92::2";
  swapUrl = "http://[${aiHost}]:11434";

  # Authelia's portal, as the OIDC issuer.
  #
  # NOTE THE SUFFIX, WHICH containers/miniflux.nix DELIBERATELY OMITS.
  # Karakeep's `OAUTH_WELLKNOWN_URL` is the FULL discovery document URL;
  # Miniflux's `OAUTH2_OIDC_DISCOVERY_ENDPOINT` is the issuer with the
  # well-known path stripped, because its library appends that itself.  Two
  # adjacent files, two conventions, each read out of the application that
  # consumes it rather than copied from its neighbour.  That is M23's lesson
  # stated as a habit.
  autheliaWellKnown = "https://auth.${baseDomain}/.well-known/openid-configuration";

  dataRoot = "/srv/state/karakeep";

  ##############################################################################
  # Secrets staging.
  #
  # NOT a bind of /run/secrets itself: that path is a symlink to a
  # per-generation directory which is REPLACED on every deploy, so an nspawn
  # bind established at container start would keep exposing a deleted
  # generation.  containers/traefik.nix carries the long form of this.
  ##############################################################################
  secretsDir = "/run/karakeep-secrets";
  oidcEnvFile = "${secretsDir}/oidc.env";

  # Declared in containers/authelia.nix, beside the other relying parties —
  # ONE GENERATOR PER RELYING PARTY is that file's rule.  Authelia takes the
  # DIGEST; this container takes the PLAINTEXT half of the same pair.
  oidcGen = config.clan.core.vars.generators.authelia-oidc-karakeep;
in {
  ##############################################################################
  # Host side — the directories, the secrets and the veth.
  ##############################################################################

  # ── The container, declared rather than assembled ─────────────────────────
  #
  # The dirs and secrets units, the `60-vb-karakeep` network, the VLAN
  # backstop, the container preamble, the in-container networking (both legs)
  # and the firewall are generated by modules/containers/nspawn.nix. What
  # stays is what is about Karakeep.
  clanarchy.containers.karakeep = {
    enable = true;

    # Sequence 15 in machines/ernst/allocations.nix, which asserts the match.
    mac = "02:00:00:90:00:15";

    # nspawn passes ids through UNMAPPED, so a number chosen inside the
    # container is a number on zdata. Pinned rather than left to the module.
    uid = karakeepUid;
    gid = karakeepGid;
    user = "karakeep";

    stateDirs = [
      {
        path = dataRoot;
        owner = karakeepUid;
        group = karakeepGid;
        mode = "0700";
      }
    ];

    secrets."oidc.env" = {
      OAUTH_CLIENT_ID = {value = "karakeep";};
      OAUTH_CLIENT_SECRET = {file = oidcGen.files."karakeep-client-secret".path;};
    };

    bindMounts."/var/lib/karakeep" = {
      hostPath = dataRoot;
      isReadOnly = false;
    };

    # The second leg: a point-to-point ULA to llama-swap on the host, for
    # auto-tagging. It costs no VRAM — the model named below is the one
    # already resident for the coding agent — which is why this is a third
    # consumer rather than an argument about the budget.
    ula = [
      {
        veth = aiVeth;
        hostAddress6 = aiHost;
        localAddress6 = aiCont;
      }
    ];

    allowFrom = [
      {
        peer = traefikAddr;
        port = karakeepPort;
      } # every browser arrives here
      {
        peer = dashboardAddr;
        port = karakeepPort;
      } # the service index's tile
    ];

    # The service itself — the irreducible half.
    config = {
      config,
      pkgs,
      lib,
      ...
    }: {
      # identical message, and the stack trace named
      # `containers.karakeep.systemd.services.karakeep-init.script`.  Keeping
      # it here also makes the grant as narrow as the mechanism allows: it
      # applies to one container and nothing else on this machine.
      #
      # (lib/mk-machine.nix once carried the same grant for a second pkgs
      # instance; that instance is gone, and so is the line.)
      #
      # THE PIN IS NIXPKGS', NOT OURS, which is the first thing worth checking
      # before permitting anything.  karakeep 0.36.0 builds with pnpm_11_27_0
      # (CVE-2026-151531/-151532) because nixpkgs' "treewide: pin newly broken
      # packages to pnpm_11_27_0" moved it there: the patched pnpm_11 (11.29.1)
      # breaks its build.  So there is no fixed pnpm this package can use.
      # (Until 2026-12 the grant was pnpm-9.15.9, for the same reason; karakeep
      # no longer uses that one, so it is gone rather than kept by habit.)
      #
      # AND IT IS BUILD-TIME ONLY.  pnpm runs inside a sandboxed derivation
      # over a lockfile whose hashes `fetchPnpmDeps` has already pinned; it is
      # in no runtime closure and nothing in this container executes it.
      # Revisit when karakeep moves off the pinned pnpm — this line should
      # come out on its own rather than be renewed by habit.
      ##########################################################################
      nixpkgs.config.permittedInsecurePackages = ["pnpm-11.27.0"];

      # The service.
      ##########################################################################
      services.karakeep = {
        enable = true;

        # Meilisearch, on the container's own loopback.  The module wires
        # MEILI_ADDR from `services.meilisearch.listenPort` itself.  Its index
        # is deliberately NOT on zdata — see the header.
        meilisearch.enable = true;

        # The headless-chromium worker that takes full-page screenshots.
        #
        # THIS IS THE LEAST PROVEN THING IN THIS FILE.  It runs chromium
        # `--no-sandbox` under `DynamicUser` with `PrivateUsers = true`, i.e. a
        # nested user namespace inside an nspawn container, which nothing else
        # on this host does.  If it refuses to start, the fallback is
        # `browser.enable = false`: bookmarks, crawling, text extraction,
        # search and tagging all keep working and only the screenshots go.
        # Do that rather than loosening the sandbox.
        browser.enable = true;

        # The OIDC client id and secret, out of the staged file rather than out
        # of the world-readable store.  The module appends this to its own
        # `/var/lib/karakeep/settings.env`, so both are read.
        environmentFile = oidcEnvFile;

        extraEnvironment = {
          # Karakeep builds every absolute URL from this — the OIDC redirect
          # above all.  Getting it wrong fails closed at Authelia with
          # `invalid_redirect_uri`, which reads as an Authelia fault.
          NEXTAUTH_URL = "https://${hostName}";

          # ── Authentication.  SEE THE HEADER — no local password exists ────
          DISABLE_PASSWORD_AUTH = "true";
          OAUTH_PROVIDER_NAME = "Authelia";
          OAUTH_WELLKNOWN_URL = autheliaWellKnown;

          # ── DISABLE_SIGNUPS GATES OAUTH TOO.  MEASURED, NOT ASSUMED. ──────
          #
          # THIS IS THE PERMANENT STATE.  It was briefly `"false"` on
          # 2026-09-19 for exactly one login, and the reason is worth keeping
          # because the next person to stand this service up will hit it.
          #
          # It shipped as `"true"` on the reading that signup-disabling governs
          # the PASSWORD form while OAuth provisioning is governed by the
          # account-linking flag below.  THAT READING IS WRONG — the flag gates
          # BOTH.  Authelia authenticated fine and Karakeep refused the
          # callback:
          #
          #     OAuth login failed: Signups are disabled in server config
          #
          # — on an instance with no local password, no signup form and no
          # accounts, i.e. a service nobody could ever get into.
          #
          # ── HOW TO ADD AN ACCOUNT, INCLUDING THE FIRST ONE ───────────────
          #
          # There is no other route: no password form, no admin "invite user",
          # no CLI.  So adding a person here is a two-deploy operation and
          # always will be:
          #
          #   1. `DISABLE_SIGNUPS = "false"` here, `clan machines update ernst`
          #   2. that person signs in once through Authelia — the account is
          #      created on the callback
          #   3. back to `"true"`, `clan machines update ernst` again
          #
          # WHILE IT IS "false", ANY Authelia identity that can pass
          # `two_factor` gets an account on first login.  On 2026-09-19 that
          # window was LAN-only, because the Cloudflare record is step 12 of
          # M27's manual steps and had deliberately not been created yet.  IT
          # WILL NOT BE LAN-ONLY NEXT TIME — the name is public now, so a
          # future repeat of this dance is a window on the internet.  Keep it
          # to minutes, and do it when nobody is waiting on a deploy.
          #
          # Left as a literal rather than an option: an option would invite
          # leaving it on.
          DISABLE_SIGNUPS = "true";

          # Karakeep links an OAuth identity to an existing local account only
          # with this set.  It is NOT what admits the first user — the line
          # above is; this was originally written as though it were, which is
          # the same mistaken reading.  Kept because it is still correct for
          # linking, and narrow because the issuer is ours and the email claim
          # comes from Authelia's own user database.
          OAUTH_ALLOW_DANGEROUS_EMAIL_ACCOUNT_LINKING = "true";

          # Nothing on this host updates itself; the answer is never actionable
          # and it is an outbound request on every start.
          DISABLE_NEW_RELEASE_CHECK = "true";

          # ── Inference.  See the header for the model choice and its cost ──
          OPENAI_BASE_URL = "${swapUrl}/v1";

          # llama-swap takes no credential; the OpenAI client library requires
          # the variable to exist before it will use the endpoint at all.  The
          # same literal Open WebUI uses in service-modules/local-ai.nix, so a
          # grep for it finds both consumers.
          OPENAI_API_KEY = "sk-no-key-required";

          # Both names must match KEYS in ernst's `roles.models` in clan.nix.
          #
          # ── ONE NAME IN BOTH SLOTS NOW (M29c), AND THAT IS THE WIN ───────
          #
          # This used to be two different models, and the header above priced
          # the consequence: `qwen2.5-vl-7b` is in the same exclusive GPU
          # group, so saving an IMAGE bookmark evicted the resident text model
          # and the next request — a human waiting on the coding agent — paid
          # a reload.  It was accepted because image bookmarks are rare.
          #
          # Qwen3.6-35B-A3B is multimodal, so the same resident model answers
          # both.  The eviction is not mitigated, it is GONE: there is no
          # second model to swap to.
          INFERENCE_TEXT_MODEL = "qwen3.6-35b-a3b-64k";
          INFERENCE_IMAGE_MODEL = "qwen3.6-35b-a3b-64k";

          INFERENCE_ENABLE_AUTO_TAGGING = "true";
          INFERENCE_ENABLE_AUTO_SUMMARIZATION = "true";
          INFERENCE_LANG = "english";

          # 8192, not the 2048 default and not the 32768 the model serves.  The
          # default truncates most long-form articles before the tagger sees
          # the argument; the full window would make every bookmark a 32k-token
          # prompt against a model a human is waiting on for something else.
          INFERENCE_CONTEXT_LENGTH = "8192";

          # 300s, not the 30s default.  llama-swap may have to LOAD a 21 GiB
          # model before the first token, and a 30-second ceiling would turn
          # every cold request into a failure that looks like a broken endpoint.
          INFERENCE_JOB_TIMEOUT_SEC = "300";

          # One at a time.  The card is shared with lgo's coding agent and with
          # Open WebUI; parallel tagging jobs would queue behind each other in
          # llama-swap anyway, and a single worker makes that visible in the
          # journal instead of as latency.
          INFERENCE_NUM_WORKERS = "1";

          # V8 heap of the HTML parse subprocess (default 512). At 512, pages
          # like heise.de/bestenlisten and github.com/openai OOM'd 130 times in
          # 30 days (to 2026-11-30); each bookmark aborts 6 times (1 + retries),
          # which trips ProcessCrashLooping. Pages that still exceed this
          # crash the same way, so treat that alert as "raise this again".
          CRAWLER_PARSER_MEM_LIMIT_MB = "2048";

          # ── THERE IS NO RETRY KNOB HERE, AND LOOKING FOR ONE IS THE TRAP ──
          #
          # Nothing below is settable; this block exists so the next person
          # does not spend an afternoon finding that out.
          #
          # MEASURED on ernst 2026-10-09, reading the deployed store path
          # (karakeep 0.32.0, apps/workers/dist/):
          #
          #   * logger-DyXDxwmR.js:30-160 is the COMPLETE zod env schema.  It
          #     declares thirteen INFERENCE_* variables — the ones above plus
          #     FETCH_TIMEOUT_SEC, MAX_OUTPUT_TOKENS, USE_MAX_COMPLETION_TOKENS,
          #     SUPPORTS_STRUCTURED_OUTPUT, OUTPUT_SCHEMA and IMAGE_MODEL.
          #     NONE of them is a retry, backoff or delay.  The only
          #     retry-shaped variables in the whole schema belong to webhooks
          #     and to the crawler's per-domain rate limiter.
          #   * shared-server-CI-y1v5_.js:2310 creates the queue with
          #     `{ defaultJobArgs: { numRetries: 3 }, keepFailedJobs: false }`
          #     — a literal, with no env override reaching it.
          #   * queue-liteque-p9Yg_mKq.js:68 re-polls at 1000 ms.
          #   * the bundled OpenAI SDK retries 5xx twice on its own
          #     (index.js:8120, `maxRetries ?? 2`) at 0.5s then 1s.
          #
          # Multiply those out and you get what the incident actually looked
          # like: ~12 requests per bookmark over ~12 s, sustained at ~60
          # requests/minute for fourteen minutes while the card was held by a
          # game and NOT ONE of them could have succeeded.
          #
          # THE BACKOFF IS SENDABLE, AND IT IS NOT SENT.  index.js:8398-8426
          # honours `retry-after-ms`, then `retry-after` in seconds or as an
          # HTTP-date, WITH NO CLAMP, and treats `x-should-retry: false` as
          # final — so a server CAN tell this client to stand down.  A 503 gate
          # on this container's leg did exactly that for three days and was
          # removed anyway; the argument is on `systemd.services.llama-swap` in
          # service-modules/local-ai.nix.
          #
          # SO THIS IS THE ACCEPTED BEHAVIOUR: while a game holds the card,
          # tagging jobs fail at roughly one request per second until the queue
          # drains, on a loopback path, and those bookmarks are re-run by hand
          # from karakeep's UI — the job burns the three retries above and
          # `keepFailedJobs: false` drops it, so `taggingStatus = failure`
          # either way.  Raising INFERENCE_JOB_TIMEOUT_SEC past the length of a
          # film would let a job ride it out, and would also let one genuinely
          # hung inference hold the single worker for that long.  Not taken.
        };
      };

      # ── 0700 ON THE ARCHIVE, AND `install -d` IS NOT WHAT DECIDES IT ──────
      #
      # FOUND BY DEPLOYING, 2026-09-19.  karakeep-dirs creates ${dataRoot} with
      # `install -d -m 0700`, and after the first start it was **0755**:
      #
      #     drwxr-xr-x 2 3038 3038  /srv/state/karakeep
      #     -rw-r--r-- 1 3038 3038  queue.db
      #
      # systemd re-asserts the mode from `StateDirectory=` on every unit start
      # and `StateDirectoryMode` defaults to 0755, so it wins over anything the
      # ordered unit did first.  containers/immich.nix recorded the identical
      # finding and this is the same one-line answer.
      #
      # THE HEADER'S ORIGINAL ARGUMENT WAS WRONG AND IS CORRECTED RATHER THAN
      # DELETED.  It predicted 0750 and reasoned that `getent group 3038` on
      # the host returns nothing, so the group bit grants nobody anything —
      # which is true, and irrelevant at 0755, because that mode carries an
      # o+r bit the argument never considered.  /srv and /srv/state are both
      # 0755 root-owned, so the traversal path is open, and ernst carries `go`:
      # the couch account that AUTOLOGINS on the television WITHOUT A PASSWORD.
      # At 0755 that session could list this directory and read `queue.db`
      # today, and every archived page, screenshot and PDF once the asset store
      # fills — bypassing the account controls this service is built out of.
      #
      # `db.db` and `settings.env` were 0600 throughout, so nothing secret was
      # exposed and no credential needs rotating.  What was exposed is the
      # shape of the archive, and what WOULD have been is its contents.
      #
      # All three units that declare `StateDirectory = "karakeep"` need it;
      # setting it on one and not the others means the next start of whichever
      # was missed puts 0755 back.
      systemd.services.karakeep-init.serviceConfig.StateDirectoryMode = "0700";
      systemd.services.karakeep-workers.serviceConfig.StateDirectoryMode = "0700";
      systemd.services.karakeep-web.serviceConfig.StateDirectoryMode = "0700";

      # ── RESTART ON CRASH: the nixpkgs module gives only the browser one ──────
      #
      # karakeep-workers and karakeep-web run with Restart=no upstream.
      # Measured 2026-11-16 22:19:45: a crawl reached a Cloudflare-fronted host,
      # Node tried its two IPv6 addresses, and both failed with ENETUNREACH,
      # since ernst is IPv4-only by decision (see `exporters.ipv6Guard`). The
      # resulting AggregateError was emitted on a TLSSocket that nothing
      # listened to, so the whole worker process exited 1. It stayed dead.
      # Every bookmark saved afterwards got no crawl, so no banner image and no
      # screenshot: "Karakeep is not loading images", 12 hours later.
      #
      # The crash is upstream's unhandled error and is not fixed here. What is
      # fixed is one bad URL taking crawling down until a human notices. The
      # queue lives in SQLite (queue.db), so jobs survive the restart and are
      # picked up again.
      #
      # A start limit of 5 in 10 min, so a deterministic crash (a poison job at
      # the head of the queue) ends in `failed` and ContainerSystemdUnitFailed
      # pages, instead of looping silently forever.
      systemd.services.karakeep-workers = {
        startLimitIntervalSec = 600;
        startLimitBurst = 5;
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "15s";
        };
      };
      systemd.services.karakeep-web = {
        startLimitIntervalSec = 600;
        startLimitBurst = 5;
        serviceConfig = {
          Restart = "on-failure";
          RestartSec = "15s";
        };
      };

      # ── Pin the ids ───────────────────────────────────────────────────────
      #
      # See the header: unmapped nspawn ids mean a container-chosen number is a
      # number on the pool.
    };
  };
}
