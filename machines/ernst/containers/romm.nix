# machines/ernst/containers/romm.nix
#
# RomM — a self-hosted ROM library manager.  It scans a directory tree of game
# files, enriches it with metadata and artwork, and serves the result as a web
# UI.  Here it is the AUTHORITATIVE ROM LIBRARY for the fleet; birte's
# RetroDECK reads a Syncthing replica of the same tree.
#
# ── WHY IT IS HERE AND NOT ON THE DECK ─────────────────────────────────────
#
#   The library has to live somewhere that is backed up, has room, and is not
#   rolled back on every boot.  birte is none of those things: it is a handheld
#   whose @home is blanked at boot, whose only large writable area is a single
#   btrfs subvolume, and which is frequently off.  ernst is all three.
#
#   THE DECK STILL GETS A FULL LOCAL COPY, and that is the whole point of the
#   topology chosen in this change.  A network mount would have been simpler —
#   no duplication, saves naturally shared — and it was rejected because a
#   Steam Deck's defining property is that it LEAVES THE HOUSE.  A library
#   reachable only on the home LAN turns the device into a console.  So: ernst
#   masters, Syncthing replicates, birte plays offline.  The cost is a second
#   full copy of the library on birte's NVMe, accepted deliberately.
#
#   The Syncthing wiring is NOT in this file — it is a clan service, declared
#   in clan.nix.  See the note there about `devices`, which is load-bearing.
#
# ── THE TREE IS SHARED WITH RetroDECK BY CONSTRUCTION ──────────────────────
#
#   RomM's recommended layout ("structure A") and RetroDECK's are the same
#   shape — `roms/<platform>/` under one root — which is why birte's
#   /games/retrodeck can be replicated here without translation:
#
#     ernst   /srv/roms/roms/<platform>/      ← this file
#     birte   /games/retrodeck/roms/<system>/ ← machines/birte/deck.nix
#
#   They agree on the common platform names (nes, snes, gba, psx) and diverge
#   on others; RomM absorbs that with a `system.platforms` mapping in its own
#   config.yml rather than anything being renamed on disk.  docs/guides/
#   birte-emulation.md is the single description of the layout.
#
# ── TIER: nspawn, since 2026-12 ────────────────────────────────────────────
#
#   nixpkgs has `services.romm`, so this follows the tier rule: a first-class
#   NixOS module means the nspawn tier (docs/architecture/machines.md). Until
#   2026-12 it was podman — RomM's image plus MariaDB in one network namespace
#   — because upstream shipped nothing else. The module runs PostgreSQL (peer
#   auth over the unix socket, so the database has no network listener at
#   all) and Redis locally, and serves the UI through nginx on the old port.
#
{
  config,
  pkgs,
  lib,
  ...
}: let
  # uid/gid 3029, reserved in machines/ernst/allocations.nix.
  #
  # LITERAL ON zdata: nspawn passes ids through unmapped (as the podman
  # container before it was rootful and unmapped), so this number is the
  # number on the pool, and the files RomM wrote under podman keep their owner.
  #
  # ITS OWN GROUP, deliberately NOT `media` (gid 3000).  `media` is the arr
  # suite's shared hardlink domain — one group so that a download, an import
  # and a library file can be the same inode.  A ROM library takes part in none
  # of that: nothing hardlinks into it, no arr writes to it, and Jellyfin does
  # not read it.  Putting ROMs in `media` would widen that group's reach for no
  # benefit.  The one principal that genuinely needs access is Syncthing, and
  # it is added to THIS group rather than the library being moved into that one.
  rommUid = 3029;
  rommGid = 3029;

  # ── L2 / L3 ───────────────────────────────────────────────────────────────
  #
  # Sequence 0e in machines/ernst/allocations.nix; the UDM-Pro's DHCP
  # reservation for this MAC is 10.0.90.22. Kept when the service moved from
  # podman to nspawn (2026-12), so nothing that points at the address changed.
  mac = "02:00:00:90:00:0e";

  # The module's nginx front end listens here; the API sits one port up on
  # loopback. Named because the firewall rule and traefik.nix agree with it.
  webPort = 8080;

  # Traefik's veth address — the ONLY source permitted to reach the web UI.
  # Same one-hop-on-br0 caveat as every sibling: these frames never reach the
  # UDM-Pro, so the container firewall below is the only enforcement point.  The
  # adjacency that makes it matter is real — 10.0.90.11 is the qBittorrent and
  # slskd microvm, one layer-2 hop away.
  traefikAddr = "10.0.90.12";

  # M26.  The arr container, because that is where the service index runs —
  # see containers/homepage.nix.  Named for the dashboard rather than for the
  # container so that grepping `dashboardAddr` across machines/ernst finds
  # every widening M26 made, in one pass.
  dashboardAddr = "10.0.90.13";

  # ── Storage: the library and the state are deliberately separate ──────────
  #
  # The LIBRARY is content: large, replaceable only by re-dumping, and the one
  # thing that has to be byte-identical with birte's copy.  It gets its own
  # dataset — see the note on the exec property below.
  #
  # The STATE is RomM's own — its database, its fetched artwork, its config and
  # its redis spool.  It goes on zdata/state.  Keeping them apart is what lets
  # Syncthing be pointed at exactly the library and nothing else: replicating a
  # live MariaDB directory to a Steam Deck would be both useless and unsafe.
  # NOT /srv/games, and containers/arr/ is the reason.  That dataset carries
  # exec ON — deliberately, because Steam and Questarr's PC games are binaries
  # that must run, and arr/ calls giving anything else a foothold there "the
  # worst place in the fleet to do it".  A ROM is data: it is read by an
  # emulator and never executed.  Putting the library on the one dataset in the
  # pool where files are allowed to run would hand that property to thousands
  # of files downloaded from the internet for no reason at all.
  #
  # So zdata/roms, its own dataset, exec=off/setuid=off/devices=off.  See
  # machines/ernst/disko.nix and the runbook in
  # docs/guides/ernst-zdata-datasets.md.
  #
  # The doubled name below (/srv/roms/roms) is RomM's layout, not an accident:
  # the DATASET is the library root, and "structure A" puts the games in a
  # `roms/` directory inside it beside `bios/`.
  libraryDir = "/srv/roms";
  stateDir = "/srv/state/romm";
  secretsDir = "/run/romm-secrets";
in {
  ##############################################################################
  # Podman is already enabled by containers/tubesync.nix (M9), the tier's first
  # occupant.  It is NOT re-enabled here — one owner, one place, so that two
  # differing `dockerCompat` definitions can never become a merge conflict that
  # only surfaces when someone edits one of them.
  ##############################################################################

  ##############################################################################
  # Keep RetroDECK's internal symlinks out of the library.
  ##############################################################################
  #
  # RetroDECK's bios/ tree is full of symlinks pointing back into its own data
  # directory — absolute paths under /home/deck/retrodeck/… that mean something
  # on birte and nothing here.  Syncthing replicates the *link*, not its
  # target, so each one lands on ernst dangling:
  #
  #   /srv/roms/bios/dc/textures
  #     -> /home/deck/retrodeck/texture_packs/retroarch-core/Flycast/textures
  #
  # RomM's scanner stats every entry and aborts the whole run on the first one
  # it cannot open — "Scan failed: File not found: /romm/library/bios/dc/
  # textures" — so a handful of broken links from the Deck stop the library
  # scanning at all.  Observed 2026-09-04: twenty of them, across pcsx2,
  # fbneo, Mupen64plus, pico-8, cemu, dc and HdPacks.  Note RetroDECK puts
  # `/pcsx2/bios` in that set — a *symlink* named bios, not the BIOS files
  # themselves, which live beside it and do sync.
  #
  # Ignored rather than deleted, and the order matters: the bios folder is
  # sendreceive, so removing them on ernst would propagate the deletion to
  # birte and take RetroDECK's texture packs with it.  An ignored path is not
  # synced in *either* direction, which makes the local copies safe to remove
  # afterwards.
  #
  # Listed by name rather than solved generically because Syncthing's ignore
  # patterns match paths, not file types — there is no "ignore symlinks".  If
  # RetroDECK grows another one, it shows up as the same scan failure naming
  # the new path, and it goes in this list.
  #
  # ── sendonly, because a list of names is not a rule ─────────────────────
  #
  # The ignore list below is twenty paths that happened to exist on 2026-09-04.
  # RetroDECK will add an emulator, that emulator will get its own symlinks,
  # and the scan will break again naming a path nobody has written down yet.
  # Enumerating symptoms does not stop the cause.
  #
  # The cause is that `bios` is sendreceive between a server that masters the
  # library and a handheld that scribbles emulator state into the same tree.
  # This file's header already calls ernst's copy the authoritative one, so
  # make the sync say that: ernst sends, and simply does not accept what birte
  # has to say about the BIOS folder. RetroDECK can then create whatever
  # internal links it likes and none of them reach the server.
  #
  # The cost, stated plainly: a BIOS file dropped on the Deck no longer
  # propagates up. Adding one now means putting it on ernst — which is where
  # the library is curated anyway, and is the same direction ROMs already
  # flow.
  #
  # `roms` is deliberately left sendreceive. The Deck is a legitimate source
  # of ROMs, and RetroDECK does not litter that tree the way it does bios/.
  #
  # The ignores stay, and are not redundant. Under sendonly a local deletion
  # is *propagated*, so without them removing those twenty stale links from
  # ernst would have pushed the deletion to birte and taken RetroDECK's
  # texture packs with it. Ignored paths are excluded in both directions,
  # which is what made the cleanup safe.
  # mkForce because the clan syncthing service sets `type` for every folder it
  # declares (sendreceive); this is a deliberate per-folder override of that,
  # not a second opinion.
  services.syncthing.settings.folders.bios.type = lib.mkForce "sendonly";

  services.syncthing.settings.folders.bios.ignorePatterns = [
    "/HdPacks"
    "/cemu/usr/save"
    "/dc/textures"
    "/fbneo/blend"
    "/fbneo/cheats"
    "/fbneo/ips"
    "/fbneo/patched"
    "/fbneo/romdata"
    "/Mupen64plus/cache"
    "/Mupen64plus/hires_texture"
    "/pcsx2/bios"
    "/pcsx2/cheats"
    "/pcsx2/cheats_ni"
    "/pcsx2/cheats_ws"
    "/pcsx2/logs"
    "/pcsx2/memcards"
    "/pcsx2/shaders"
    "/pcsx2/textures"
    "/pico-8/carts"
    "/pico-8/cdata"
  ];

  ##############################################################################
  # The group, and the one other principal that gets into it.
  ##############################################################################

  users.groups.romm = {
    gid = rommGid;

    # Membership declared from the GROUP side rather than as
    # `users.users.syncthing.extraGroups`, and that is deliberate.
    #
    # Writing `users.users.syncthing.extraGroups` is a DEFINITION of that
    # user: it instantiates the submodule, so on a machine where the syncthing
    # module has not defined the rest of the account the build fails with
    # assertions about `isSystemUser` and an unset `group` that mention
    # neither RomM nor Syncthing.  Wrapping it in `lib.mkIf` does NOT help —
    # naming the attribute path is enough to instantiate it.  Both were
    # measured, in that order, by removing ernst from the syncthing instance.
    #
    # `members` names a user without defining one, so it is inert when the
    # account does not exist and correct when it does.
    members = ["syncthing"];
  };

  # Syncthing replicates the library to birte, so it needs to read and write
  # inside it.  It is added to `romm` rather than the library being handed to
  # a group Syncthing already had — the narrower of the two changes.
  #
  # The clan syncthing service runs as user/group `syncthing` (see
  # clanServices/syncthing in clan-core); this only adds a supplementary group
  # to that account and does not otherwise touch it.
  #
  # (The membership itself is declared on the group above — see the note there
  # for why it is not `users.users.syncthing.extraGroups`.)

  ##############################################################################
  # The network namespace, its veth, and its firewall.
  ##############################################################################

  ##############################################################################
  # Secrets.
  ##############################################################################

  # All three are GENERATED, not prompted — nobody types them, nothing outside
  # the repo needs to know them, and a prompt would only invite a weak value.
  # The same call M9's Django key and M14's Storyteller key made.

  # Signs sessions.  Upstream's own instruction is `openssl rand -hex 32`.
  # Losing it logs everyone out; leaking it is worse.
  clan.core.vars.generators.romm-auth-secret = {
    files."secret-key".secret = true;
    runtimeInputs = [pkgs.coreutils pkgs.openssl];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/secret-key"
    '';
  };

  # ── Metadata provider credentials.  PROMPTED, not generated ─────────────
  #
  # The three above are generated because nobody types them.  These are the
  # opposite: they are credentials for accounts that exist outside this clan,
  # so the only source is the operator.
  #
  # THEY ARE NOT A UI SETTING.  RomM reads every metadata provider's
  # credentials from the ENVIRONMENT at startup and its API only reports which
  # sources came out enabled — `/api/heartbeat` on 5.2.0 answers
  #
  #   "STEAMGRIDDB_API_ENABLED": false, "IGDB_API_ENABLED": false,
  #   "HASHEOUS_API_ENABLED": true
  #
  # so there is no field in the web UI that could set them.  That is why this
  # is a clan var and a container env var rather than a note telling someone to
  # click something.
  #
  # OPTIONAL BY CONSTRUCTION.  An empty answer is a valid answer: RomM treats a
  # missing or empty key as "source disabled" and carries on with Hasheous,
  # which needs no account at all.  So this prompt never blocks a deploy on a
  # credential the operator does not have yet — press enter and revisit it with
  # `clan vars generate ernst --generator romm-metadata-keys --regenerate`.
  #
  # That optionality is NOT free: clan stores no secret for a blank answer, so
  # the var's path becomes `/no-such-path`.  It only holds because romm-secrets
  # reads these through `optional_secret` rather than a bare `cat` — see the
  # comment there before changing either.
  clan.core.vars.generators.romm-metadata-keys = {
    files."steamgriddb-api-key".secret = true;
    files."igdb-client-id".secret = true;
    files."igdb-client-secret".secret = true;

    prompts."steamgriddb-api-key" = {
      description = "SteamGridDB API key for RomM cover art (steamgriddb.com/profile/preferences/api) — blank to leave disabled";
      type = "hidden";
    };
    # IGDB is RomM's primary metadata source and the one that fills in names,
    # release dates and genres; SteamGridDB only supplies artwork.  Prompted
    # together because they are the same errand, and because the same IGDB
    # application already backs Questarr.
    prompts."igdb-client-id" = {
      description = "IGDB (Twitch) client ID for RomM metadata — blank to leave disabled";
      type = "hidden";
    };
    prompts."igdb-client-secret" = {
      description = "IGDB (Twitch) client secret for RomM metadata — blank to leave disabled";
      type = "hidden";
    };

    runtimeInputs = [pkgs.coreutils];
    script = ''
      # `tr -d` strips the trailing newline the prompt adds: these end up in an
      # env file, where a newline would terminate the value early and leave the
      # next line looking like a stray assignment.
      for f in steamgriddb-api-key igdb-client-id igdb-client-secret; do
        tr -d '\n' < "$prompts/$f" > "$out/$f"
      done
    '';
  };

  # ── The second-tier metadata providers ──────────────────────────────────
  #
  # A SEPARATE GENERATOR, DELIBERATELY.  Adding files to
  # `romm-metadata-keys` above would change that generator, and clan re-runs a
  # generator as a unit — so it would re-prompt for the IGDB and SteamGridDB
  # credentials that are already stored and working.  Splitting keeps this an
  # additive errand: answer the new prompts, leave the old ones untouched.
  #
  # WHY BOTHER, given IGDB is already enabled.  Measured on this library
  # (2026-09-07, 37,896 ROMs): IGDB matched 24,301 and 22,860 got a summary —
  # about 64%.  The missing third is not random.  It is ROM hacks, bad dumps
  # and pirate multicarts — `100-in-1 Contra Function 16`, `[hM02]`, `[a1]`,
  # `110-in-1 (Menu)` — which IGDB does not catalogue at all, because IGDB
  # catalogues *published games*.  No amount of retrying IGDB reaches them.
  #
  # ScreenScraper is the one that does: it matches on file hash rather than
  # name, and its corpus is community dumps, which is exactly this population.
  # It needs a personal account *on top of* the dev credentials RomM ships
  # (`SCREENSCRAPER_DEV_ID=zurdi15` is RomM's author, not us) — `ss_handler.py`
  # gates on `bool(SCREENSCRAPER_USER and SCREENSCRAPER_PASSWORD)`, so without
  # a user account the source reports enabled=false however good the dev
  # credentials are.  That is why /api/heartbeat showed
  # `"SS_API_ENABLED": false, "SS_DEV_CREDENTIALS_SET": true`.
  #
  # Same empty-answer contract as the generator above: blank leaves the source
  # disabled and the deploy still succeeds.
  clan.core.vars.generators.romm-metadata-keys-extra = {
    files."screenscraper-user".secret = true;
    files."screenscraper-password".secret = true;
    files."retroachievements-api-key".secret = true;

    prompts."screenscraper-user" = {
      description = "ScreenScraper username (screenscraper.fr) — hash-based matching, best for hacks and multicarts IGDB misses; blank to leave disabled";
      type = "hidden";
    };
    prompts."screenscraper-password" = {
      description = "ScreenScraper password — blank to leave disabled";
      type = "hidden";
    };
    # NO MOBYGAMES PROMPT, DELIBERATELY.  MobyGames' API is a paid tier and
    # there is no key for this clan, so declaring the prompt only ever produces
    # a blank answer — and a blank answer is not a stable state in clan: it
    # stores no secret, so `clan machines update` re-prompts for it on every
    # single deploy and aborts outright when there is no TTY (termios error out
    # of clan_lib/vars/prompt.py).  Add the prompt back at the moment there is
    # a key to type into it, not before.
    prompts."retroachievements-api-key" = {
      description = "RetroAchievements API key (retroachievements.org/controlpanel.php) — blank to leave disabled";
      type = "hidden";
    };

    runtimeInputs = [pkgs.coreutils];
    script = ''
      # Same newline strip as romm-metadata-keys: these land in an env file.
      for f in screenscraper-user screenscraper-password retroachievements-api-key; do
        tr -d '\n' < "$prompts/$f" > "$out/$f"
      done
    '';
  };

  ##############################################################################
  # The container: services.romm, nspawn tier (modules/containers/nspawn.nix).
  ##############################################################################
  #
  # UNTIL 2026-12 THIS WAS PODMAN — RomM's image plus MariaDB — because upstream
  # shipped no other way. nixpkgs now has `services.romm`, and a first-class
  # module puts a service on the nspawn tier (docs/architecture/machines.md).
  # The module wants PostgreSQL (peer auth, created locally) and its own Redis;
  # the MariaDB data was not carried over: the library is rescanned into a
  # fresh database (decided 2026-12-04 — the artwork was incomplete anyway).
  #
  # Same MAC (so the same DHCP-reserved 10.0.90.22), same port 8080 (nginx, the
  # module's front end, in front of the API on loopback), same uid 3029: the
  # Traefik backend, the homepage widget and every file on zdata are unchanged.
  clanarchy.containers.romm = {
    enable = true;
    inherit mac;
    uid = rommUid;
    gid = rommGid;
    user = "romm";

    # The library is its own dataset; the guard names the MOUNT POINT.
    extraGuardedMounts = [
      {
        path = libraryDir;
        source = "zdata/roms";
        fstype = "zfs";
      }
    ];

    # 2770 root:romm on the library so a human can drop a ROM in; 0750 on the
    # state tree, which only RomM touches; PostgreSQL's own directory as its
    # upstream-static uid (71) wants it.
    stateDirs =
      [
        {
          path = libraryDir;
          owner = "root";
          group = rommGid;
          mode = "2770";
        }
        {
          path = "${libraryDir}/roms";
          owner = "root";
          group = rommGid;
          mode = "2770";
        }
        {
          path = "${libraryDir}/bios";
          owner = "root";
          group = rommGid;
          mode = "2770";
        }
        {
          path = stateDir;
          owner = rommUid;
          group = rommGid;
          mode = "0750";
        }
        {
          path = "${stateDir}/postgresql";
          owner = 71;
          group = 71;
          mode = "0700";
        }
      ]
      ++ map (d: {
        path = "${stateDir}/${d}";
        owner = rommUid;
        group = rommGid;
        mode = "0750";
      })
      ["resources-nixpkgs" "assets" "config"];

    # Optional keys pass through empty, which RomM reads as "provider off" —
    # the same as the hand-written staging unit this replaced.
    secrets."romm.env" = let
      meta = config.clan.core.vars.generators.romm-metadata-keys.files;
      extra = config.clan.core.vars.generators.romm-metadata-keys-extra.files;
    in {
      ROMM_AUTH_SECRET_KEY = {
        file = config.clan.core.vars.generators.romm-auth-secret.files."secret-key".path;
        required = true;
      };
      STEAMGRIDDB_API_KEY.file = meta."steamgriddb-api-key".path;
      IGDB_CLIENT_ID.file = meta."igdb-client-id".path;
      IGDB_CLIENT_SECRET.file = meta."igdb-client-secret".path;
      SCREENSCRAPER_USER.file = extra."screenscraper-user".path;
      SCREENSCRAPER_PASSWORD.file = extra."screenscraper-password".path;
      RETROACHIEVEMENTS_API_KEY.file = extra."retroachievements-api-key".path;
    };

    bindMounts = {
      # Read-write: RomM accepts uploads through the web UI.
      "/var/lib/romm/library" = {
        hostPath = libraryDir;
        isReadOnly = false;
      };
      # Artwork and metadata. A NEW tree since the move to services.romm: the
      # old `resources/` (46 GB, measured 2026-12-05) is keyed by the MariaDB
      # ids of the old install and would only sit beside the re-fetched art.
      # It, `mysql/` and `redis/` are left on disk for a human to delete.
      # Saves/states (assets) and config.yml (the RetroDECK platform mapping)
      # carry over as they are.
      "/var/lib/romm/resources" = {
        hostPath = "${stateDir}/resources-nixpkgs";
        isReadOnly = false;
      };
      "/var/lib/romm/assets" = {
        hostPath = "${stateDir}/assets";
        isReadOnly = false;
      };
      "/var/lib/romm/config" = {
        hostPath = "${stateDir}/config";
        isReadOnly = false;
      };
      "/var/lib/postgresql" = {
        hostPath = "${stateDir}/postgresql";
        isReadOnly = false;
      };
    };

    allowFrom = [
      {
        peer = traefikAddr;
        port = webPort;
      }
      {
        peer = dashboardAddr;
        port = webPort;
      }
    ];
  };

  clanarchy.containers.romm.config = {
    services.romm = {
      enable = true;
      # The API, behind the module's nginx; nginx takes the old port.
      port = webPort + 1;
      environmentFile = "${secretsDir}/romm.env";
      nginx.virtualHost = "romm.goclan.org";
      extraEnvironment = {
        TZ = "Europe/Berlin";
        HASHEOUS_API_ENABLED = "true";
        # Keyless sources, off by default upstream. LaunchBox: a local copy of
        # its games DB (covers, matching by name). PlayMatch: hash matching
        # into IGDB. Steam and Flashpoint: PC games. HowLongToBeat: play times.
        LAUNCHBOX_API_ENABLED = "true";
        PLAYMATCH_API_ENABLED = "true";
        STEAM_API_ENABLED = "true";
        FLASHPOINT_API_ENABLED = "true";
        HLTB_API_ENABLED = "true";
        # ScreenScraper stays "invalid" whatever account is set: it also needs
        # the developer id/password that upstream injects into its Docker
        # image only (SCREENSCRAPER_DEV_ID/_PASSWORD; ss_handler.py
        # has_dev_credentials). A packaged-from-source build has none.
        # TLS ends at Traefik, which nginx here cannot see; without these the
        # module would build http:// links and insecure session cookies.
        ROMM_BASE_URL = "https://romm.goclan.org";
        ROMM_SESSION_SECURE_COOKIE = "true";
      };
    };

    # The module's tmpfiles make every dataDir subdirectory 0750 romm:romm —
    # and `d` re-owns an EXISTING directory, which here is the bind-mounted
    # library: /srv/roms must stay 2770 root:romm (humans add ROMs, Syncthing
    # replicates it to birte). Same owner and mode as the host's dirs unit.
    systemd.tmpfiles.settings."10-romm"."/var/lib/romm/library".d = lib.mkForce {
      mode = "2770";
      user = "root";
      group = "romm";
    };

    # nginx on the old port, and the default server, so the homepage widget's
    # request by address lands here too.
    services.nginx.virtualHosts."romm.goclan.org" = {
      default = true;
      listen = [
        {
          addr = "0.0.0.0";
          port = webPort;
        }
      ];
    };

    # A library scan hashes every new file — hours of IO on a first scan —
    # next to Jellyfin transcodes, the TV and inference. Bounded and sometimes
    # waited on, hence milder than Storyteller's 15/20.
    systemd.services.romm.serviceConfig = {
      Nice = 10;
      CPUWeight = 40;
    };
    systemd.services.romm-worker.serviceConfig = {
      Nice = 10;
      CPUWeight = 40;
    };
    systemd.services.romm-scan-worker.serviceConfig = {
      Nice = 10;
      CPUWeight = 40;
    };
  };

  # SCANS HAVE THEIR OWN QUEUE since RomM 5.4 (`scans`, handler/redis_handler.py
  # SCAN_QUEUE_NAME), and the nixpkgs module's romm-worker runs `rq worker high
  # default low` only — so every scan failed with "No scan worker is listening"
  # (measured 2026-12-05). A second worker on that queue, cloned from the
  # module's own unit so environment, user and hardening stay in step. The
  # wrapper appends its arguments after `high default low`, so this one serves
  # those too; it is the only one on `scans`, so scans still run one at a time.
  imports = [
    {
      clanarchy.containers.romm.config = {
        config,
        lib,
        ...
      }: let
        w = config.systemd.services.romm-worker;
      in {
        systemd.services.romm-scan-worker = {
          description = "RomM RQ worker (library scans)";
          inherit (w) wantedBy after requires environment;
          serviceConfig =
            builtins.removeAttrs w.serviceConfig ["ExecStart"]
            // {
              ExecStart = lib.mkForce "${config.services.romm.package}/bin/romm-worker scans";
            };
        };
      };
    }
  ];
}
