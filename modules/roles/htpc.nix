# HTPC role — couch machine: boots into Steam Big Picture or Kodi, and
# "Switch to Desktop" opens Plasma Bigscreen, KDE's TV shell — the switching
# of a Steam Deck under Jovian (birte), on ordinary hardware.
#
# ── Why this is not Jovian ────────────────────────────────────────────────
# Jovian-NixOS is Steam *Deck hardware* enablement (Deck kernel, OLED
# panel, controller, power, firmware) and upstream supports only
# nixos-unstable.  Gaming Mode itself is not Jovian's: nixpkgs 26.05 ships
# `programs.steam.gamescopeSession`, which registers a gamescope-driven
# Steam session with the display manager.  A desktop HTPC needs the
# session, not the Deck hardware — so this role runs on stock nixpkgs
# without Jovian and stays compatible with ZFS.  birte still uses
# Jovian because birte really is a Deck.
#
# ── What Jovian *does* provide that we reimplement ────────────────────────
# `steamos-session-select`, the helper behind Steam's in-UI "Switch to
# Desktop" button.  It is not in nixpkgs (checked 26.05: absent from both
# nixos/modules and pkgs).  Rather than adopting Jovian for one script, the
# role ships its own — see the session plumbing below.
#
# ── How switching works ───────────────────────────────────────────────────
# `services.displayManager.defaultSession` is evaluated at build time, so it
# cannot be flipped at runtime.  Instead the autologin runs a single wrapper,
# `clanarchy-session-run`, which reads a state file and runs the gamescope
# Steam session, Kodi or Plasma Bigscreen (the desktop).
# Switching is then "write the file, restart the display manager" —
# the same shape as SteamOS.  The display manager is greetd with
# noctalia-greeter; restarting it runs its autologin (`initial_session`) again.
#
#   /var/lib/clanarchy-session/current
#     "gamescope" | "desktop" | "kodi"
#
# The same three words birte's `steamos-session-select` takes. "plasma" and
# "bigscreen" are still accepted everywhere a mode is read, as aliases of
# "desktop": the first is what Steam passes, the second what a state file
# written before 2026-12 may hold (Bigscreen was a mode of its own then).
#
# ── Ways to switch, without a terminal ─────────────────────────────────────
#
#   from Big Picture   power menu → "Switch to Desktop"     → desktop
#                      Library → "Media Mode"               → kodi
#   from Kodi          power menu → Exit                    → Big Picture
#                      Favourites → "Gaming Mode"           → Big Picture
#                      Favourites → "Desktop"               → desktop
#   from the desktop   apps → "Return to Gaming Mode"       → Big Picture
#                      apps → "Return to Media Mode"        → kodi
#   log out            (the desktop)                        → noctalia-greeter
#   from the greeter   Bigscreen | Kodi | Steam             → that arm
#
# The greeter lists exactly those three and nothing else (see `sessions`), and
# with autologin on the couch user needs no password there either.
#
# Plus `clanarchy-session-select <mode>` over SSH.
#
# The directory is owned by the couch user so the switch needs no root, and a
# polkit rule lets that user restart display-manager.service (and nothing
# else).
#
# ── The desktop: Plasma Bigscreen ─────────────────────────────────────────
# An ordinary arm of the wrapper (modules/desktop/plasma-bigscreen.nix). Until
# 2026-12 it was a second media mode beside an Umbriel desktop, and before
# that an nspawn container that never showed a picture (no seat for KWin in a
# container); docs/guides/htpc-bigscreen.md has that history.
#
# ── Relogin ───────────────────────────────────────────────────────────────
# SDDM's `Relogin=true` used to log the couch user straight back in when a
# session ended. greetd has no such thing, so the wrapper does it: when
# Steam or Kodi exits (or crashes) and nobody asked for a switch, it restarts
# the display manager, which runs the autologin again. The desktop arm does
# not — leaving it is a log-out, and lands on the greeter.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.roles.htpc;
  # The media client (modules/desktop/kodi.nix), one of the switcher's arms.
  kodi = config.clanarchy.desktop.kodi;

  stateDir = "/var/lib/clanarchy-session";
  stateFile = "${stateDir}/current";

  # Records that the gaming hold — not a person — is what stopped the compute
  # units, so leaving the gaming session restarts only what this stopped.
  # Without it, switching away would `start` a unit somebody had deliberately
  # taken down, which is the mistake `gpu.preempt.units` avoids by using
  # `try-restart`.
  heldMarker = "${stateDir}/gpu-held";

  # The compositors this role can start, as `pkill -f` patterns. Used to tear
  # the outgoing session down explicitly — see the switcher, which explains why
  # restarting the display manager is not enough on its own.
  #
  # Matched on the cmdline rather than the binary name because gamescope is
  # exec'd through a wrapper (`steam-gamescope`), so `pkill -x` would miss it.
  #
  # `pkill -f` ON THE CMDLINE RAISES AN OBVIOUS SELF-MATCH WORRY, and it does
  # not apply: the patterns live in the script FILE, so the running shell's
  # cmdline is `clanarchy-session-select <mode>` and contains none of them.
  # MEASURED on ernst 2026-10-13 with a script file invoked as `… kodi`, with
  # Kodi up and gamescope down:
  #
  #   no match: gamescope --steam
  #   MATCH:    kodi.bin
  #   no match: startplasma-wayland   (the desktop arm's compositor then)
  #
  # Note the trap for whoever re-checks this INTERACTIVELY: a pattern typed on
  # a shell's command line matches that shell, so the same test run as a
  # one-liner reports every pattern alive. Put it in a file.
  sessionProcessPatterns =
    ["gamescope --steam"]
    ++ lib.optional kodi.enable "kodi.bin"
    # The desktop arm, Plasma Bigscreen: Plasma's session and its compositor.
    ++ ["startplasma-wayland" "kwin_wayland"];

  # Drop-box for "please switch to <mode>", read by a root service on the host.
  #
  # Writers: Kodi's favourites, and Steam's "Media Mode" library entry: a program
  # launched INSIDE gamescope cannot run the switcher itself, because the
  # switcher's first act is to kill gamescope — and with it Steam and the
  # entry's own process — before it reaches the display-manager restart.
  # Writing the word and exiting leaves the switch to something outside the
  # session. The host validates it against the names the switcher accepts.
  requestFile = "${stateDir}/request";

  # The exact set of units the couch user may start/stop. Kept as a list so
  # the polkit rule below is a membership test rather than a growing chain of
  # string comparisons.
  #
  # BOTH names of the display manager. `display-manager.service` is an alias
  # of greetd.service, and systemd hands polkit the unit's real Id, whatever
  # name the caller typed. With only the alias listed (as under SDDM, where
  # the lookup happened to match) the grant never applied: MEASURED on ernst
  # 2026-12-05, leaving Kodi — `systemctl restart display-manager.service`
  # as go asked for admin's password on the TV, timed out, and the session
  # ended on the greeter instead of in Big Picture.
  manageableUnits =
    [
      "display-manager.service"
      "greetd.service"
    ]
    ++ lib.optional (cfg.gpu.preempt.units != []) "clanarchy-gpu-preempt.service";

  # Where the crash-loop breaker keeps its working state.
  #
  # ON tmpfs AND NOT IN stateDir, deliberately. Two reasons, and the first is
  # the one that matters: a reboot has to be a fresh start. Someone who power
  # cycles the machine after a bad evening should get Big Picture back, not a
  # counter that remembers six relogins from before the reboot and demotes
  # them again on the second crash.
  #
  # The second is that /run costs nothing to get right. stateDir needs the `z`
  # tmpfiles rule below precisely because a root-owned write there leaves a
  # file the couch user cannot update — and a breaker that silently cannot
  # write its counter is a breaker that silently never trips.
  #
  # The durable record is the journal, which is in the persist set; these two
  # files only describe what is happening now, which is what /run is for.
  runDir = "/run/clanarchy-session";
  startLog = "${runDir}/starts";
  breakerNote = "${runDir}/breaker-note";

  # Set by the switcher just before it stops the running session, and read
  # by the Kodi arm of the session wrapper when Kodi exits cleanly: "this
  # exit was a switch, not the user leaving Kodi". Without it the two look
  # identical, because the state file says `kodi` in both cases when the
  # switch is TO kodi — and the wrapper then demoted the machine to the
  # gaming session. MEASURED on ernst 2026-11-12: restarting Kodi with
  # `clanarchy-session-select kodi` landed the TV in Big Picture.
  # Cleared at the start of every session, so a marker left by a switch that
  # had no Kodi to stop cannot swallow the user's next real exit.
  switchMarker = "${runDir}/switching";

  # Set by `clanarchy-session-select logout`: end the session for good and
  # leave the greeter on screen, rather than logging back in (see Relogin in
  # the header).
  logoutMarker = "${runDir}/logout";

  # The TV's card under a name without colons. KWIN_DRM_DEVICES (Bigscreen)
  # is a colon-separated list, so the by-path
  # name (`pci-0000:03:00.0-card`) cannot be passed; the udev rule below adds
  # this alias to the same node.
  tvCard = "/dev/dri/clanarchy-tv";

  # Wait for the TV before handing the card to a compositor.
  #
  # gamescope opens the DRM node of the GPU it selects, and if that card has no
  # connected connector it fails backend creation and then segfaults on the way
  # out.  Verified on ernst 2026-08-19, three times in a row:
  #
  #   drm: opening DRM node '/dev/dri/card1'
  #   drm:   HDMI-A-1 (disconnected)     [DP-1..3 likewise]
  #   drm: cannot find any connected connector!
  #   Error drm: Failed to find a primary plane
  #   Failed to create backend.
  #   steam-gamescope: … Segmentation fault (core dumped)
  #
  # A TV that is switched off — or showing another input — drops HPD, so the
  # connector really does read `disconnected`.  That is the ordinary resting
  # state of a living-room machine, not an edge case, and it must not be what
  # decides whether the machine has a session.  Without this the session exits
  # in under a second, the display manager falls back to the greeter, and the
  # TV shows a login form forever after — the couch user never gets Big
  # Picture at all (seen under SDDM).
  #
  # Waiting holds the VT instead, and Big Picture starts the moment the TV
  # wakes.  It applies to every arm: the desktop's compositor has no more to do
  # with a card that has no output than gamescope does.
  #
  # The card is resolved from the PCI address at RUNTIME and never from a cardN
  # name: numbering on this board is inverted (the dGPU is card1) and can flip
  # on a kernel bump — the same reason machines/ernst/containers/jellyfin.nix
  # pins the iGPU by PCI path.
  #
  # Fail-open when the address resolves to no DRM card: that is a configuration
  # error rather than a dark TV, and blocking on it would turn a typo into a
  # machine with neither a session nor a greeter.  Start, fail visibly, and let
  # the relogin loop below make the failure repeat where it can be read.
  # Sound has to come out of the same card the picture does.
  #
  # A GPU's HDMI audio is function .1 of the same PCI device as its display
  # function .0, so the TV's speakers hang off `<gpu>.1` and nothing else. On
  # a two-GPU box both cards present an HDMI sink, they arrive with identical
  # priority (600/600 as shipped), and which one WirePlumber picks as default
  # is then down to enumeration order — i.e. whichever card the kernel probed
  # first. On ernst that lands on the *iGPU*, whose HDMI goes to the KVM and
  # not to the living room: picture on the TV, sound into a device with no
  # speakers attached. Observed 2026-09-04 — Jellyfin played Avatar with the
  # default sink on "Radeon HD Audio Controller" and no audio in the room.
  #
  # Derived from `display.gpuPciAddress` rather than written out separately so
  # the two cannot drift: the option that decides which card draws the picture
  # is the one that decides where the sound goes.
  #
  # Matched on the PCI prefix and not the full node name, because the trailing
  # part encodes which HDMI connector is in use (`hdmi-stereo-extra3` = the
  # TV's current HDMI 4). Moving the cable to another port on the same card
  # renames the node; it must not silently un-fix this.
  tvAudioNodeMatch = let
    # 0000:03:00.0 (display) -> 0000:03:00.1 (its HDMI audio function)
    audioAddress = (lib.removeSuffix ".0" cfg.display.gpuPciAddress) + ".1";
    # PipeWire spells PCI addresses with underscores for the colons, keeping
    # the dot before the function: 0000:03:00.1 -> 0000_03_00.1
    prefix = "alsa_output.pci-" + builtins.replaceStrings [":"] ["_"] audioAddress + ".";
  in
    "~" + builtins.replaceStrings ["."] ["\\."] prefix + ".*";

  # The ALSA *card* behind those nodes. Same address arithmetic, different
  # object: profiles are a property of the card, nodes are what a profile
  # produces, so display.audioProfile cannot match on tvAudioNodeMatch
  # above. Exact rather than a regex — there is one card at one address.
  tvAudioCardName = let
    audioAddress = (lib.removeSuffix ".0" cfg.display.gpuPciAddress) + ".1";
  in
    "alsa_card.pci-" + builtins.replaceStrings [":"] ["_"] audioAddress;

  waitForDisplay = lib.optionalString (cfg.display.gpuPciAddress != null) ''
    drmDir=/sys/bus/pci/devices/${cfg.display.gpuPciAddress}/drm
    set -- "$drmDir"/card[0-9]*
    if [ ! -d "$1" ]; then
      printf 'clanarchy-session: no DRM card at PCI %s — starting anyway\n' \
        '${cfg.display.gpuPciAddress}' >&2
    else
      card=$1
      waited=0
      until [ -n "''${connected:-}" ]; do
        for statusFile in "$card"/*/status; do
          [ -e "$statusFile" ] || continue
          [ "$(< "$statusFile")" = connected ] && connected=yes
        done
        [ -n "''${connected:-}" ] && break
        if [ $(( waited % 60 )) -eq 0 ]; then
          printf 'clanarchy-session: no connected output on %s — waiting for the TV\n' \
            "$card" >&2
        fi
        ${pkgs.coreutils}/bin/sleep 2
        waited=$(( waited + 2 ))
      done
    fi
  '';

  # Runtime session dispatcher.  Runs as the logged-in user; only reads.
  #
  # `steam-gamescope` is referenced through /run/current-system/sw/bin rather
  # than by store path on purpose: nixpkgs builds it as a private `let`
  # binding inside programs/steam.nix and only exposes it by appending it to
  # environment.systemPackages when gamescopeSession.enable is set.  It is
  # NOT part of `programs.steam.package` — pointing there yields a path that
  # does not exist, and the session fails to start.  The system profile is
  # the only stable handle we get.
  # ── THE CRASH-LOOP BREAKER ────────────────────────────────────────────
  #
  # Counts session entries that nobody asked for, and demotes rather than
  # letting the display manager relogin a failing session forever.
  #
  # WHY IT LIVES HERE AND NOT IN A UNIT. systemd's StartLimitBurst on
  # display-manager.service looks like the right tool and is not: a
  # compositor that aborts does not take the display manager down with it.
  # MEASURED on ernst 2026-10-09 (under SDDM) — gamescope dumped core nine
  # times between 20:27:46 and 20:38:15 while display-manager.service stayed
  # `active (running)` throughout. The relogin restarts the SESSION (SDDM's
  # `Relogin=true` then, the wrapper's own `relogin` now), and this wrapper is
  # the only thing in the loop that sees every start.
  #
  # WHAT COUNTS. Only starts that follow an unexpected death. A deliberate
  # switch clears the counter in `clanarchy-session-select`, and a clean Kodi
  # exit clears it on its own branch below, so what is left is exactly
  # "something died and we were put back".
  crashBreaker =
    lib.optionalString
    (cfg.crashLoop.enable && cfg.crashLoop.fallbackChain != []) ''
          now=$(${pkgs.coreutils}/bin/date +%s)
          cutoff=$(( now - ${toString cfg.crashLoop.windowSec} ))

          starts=1
          kept=""
          if [ -r ${startLog} ]; then
            while read -r t; do
              case "$t" in ''' | *[!0-9]* ) continue ;; esac
              if [ "$t" -ge "$cutoff" ]; then
                kept="$kept$t
      "
                starts=$(( starts + 1 ))
              fi
            done < ${startLog}
          fi
          printf '%s%s\n' "$kept" "$now" > ${startLog} 2>/dev/null || true

          if [ "$starts" -ge ${toString cfg.crashLoop.threshold} ]; then
            next=""
            seen=""
            for m in ${lib.concatStringsSep " " cfg.crashLoop.fallbackChain}; do
              if [ -n "$seen" ] && [ -z "$next" ]; then next="$m"; fi
              if [ "$m" = "$mode" ]; then seen=yes; fi
            done
            # A mode that is not in the chain at all — `gamescope`, normally —
            # enters it at the top rather than being treated as its last rung.
            if [ -z "$seen" ]; then
              next="${builtins.head cfg.crashLoop.fallbackChain}"
            fi

            if [ -n "$next" ]; then
              printf 'clanarchy-session: %s started %s times in %ss — demoting to %s\n' \
                "$mode" "$starts" '${toString cfg.crashLoop.windowSec}' "$next" >&2
              printf '%s: %s looped (%s starts), demoted to %s\n' \
                "$(${pkgs.coreutils}/bin/date -Is)" "$mode" "$starts" "$next" \
                > ${breakerNote} 2>/dev/null || true
              printf '%s\n' "$next" > ${stateFile}
              : > ${startLog} 2>/dev/null || true
              mode="$next"
            else
              # END OF THE CHAIN. Do NOT exit — exiting is what the wrapper
              # answers with another relogin, which is the loop this exists to
              # break. Holding the session process open is what stops it, and it
              # leaves a message on the screen instead of a black flicker.
              printf 'clanarchy-session: %s also looped (%s starts). Every fallback is exhausted.\n' \
                "$mode" "$starts" >&2
              printf 'Nothing further to try automatically. Over SSH:\n' >&2
              # Under SDDM the session's stderr went to its per-session log and
              # not the journal (MEASURED 2026-10-12). greetd hands it to the
              # journal, under the session's scope. Advice on a screen nobody
              # can scroll has to be the command that actually works.
              printf '  journalctl -b _UID=$(id -u ${cfg.user}) | grep clanarchy-session\n' >&2
              printf '  clanarchy-session-select gamescope   # to clear and retry\n' >&2
              printf '%s: %s looped (%s starts), chain exhausted — holding\n' \
                "$(${pkgs.coreutils}/bin/date -Is)" "$mode" "$starts" \
                > ${breakerNote} 2>/dev/null || true
              while :; do ${pkgs.coreutils}/bin/sleep 3600; done
            fi
          fi
    '';

  # Ask the host to hand back GPU memory before a compositor takes the card.
  #
  # AFTER waitForDisplay, not before: with the TV off the wait blocks for as
  # long as it takes, and evicting a model for a session that has not started
  # would be a daily tax for nothing.
  #
  # Never fatal. A session that refuses to start because the inference server
  # would not bounce is strictly worse than one that starts and might abort —
  # the second case at least has the breaker behind it.
  gpuPreempt = lib.optionalString (cfg.gpu.preempt.units != []) ''
    ${pkgs.systemd}/bin/systemctl start --no-ask-password \
      clanarchy-gpu-preempt.service \
      || printf 'clanarchy-session: GPU preempt failed — starting anyway\n' >&2
  '';

  sessionRun = pkgs.writeShellScript "clanarchy-session-run" ''
    set -eu
    mode="$(cat ${stateFile} 2>/dev/null || echo ${cfg.defaultSession})"
    # An argument is an explicit pick (a greeter entry, without autologin):
    # record it like a switch would, and do not count it as a crash restart.
    if [ $# -gt 0 ]; then
      mode="$1"
      printf '%s\n' "$mode" > ${stateFile} 2>/dev/null || true
      rm -f ${startLog} ${breakerNote}
    fi
    rm -f ${switchMarker}
    ${crashBreaker}
    ${waitForDisplay}
    ${gpuPreempt}
    # greetd has no SDDM-style `Relogin=true`. When an arm ends on its own —
    # Steam's Exit, Kodi's Exit, a crash — log the couch user back in by
    # restarting the display manager (the couch user may; see the polkit
    # rule), which runs greetd's initial_session again. NOT after a switch
    # (the switcher restarts it itself) or an explicit log-out.
    relogin() {
      if [ -e ${switchMarker} ]; then exit 0; fi
      if [ -e ${logoutMarker} ]; then rm -f ${logoutMarker}; exit 0; fi
      exec ${pkgs.systemd}/bin/systemctl --no-block restart display-manager.service
    }

    case "$mode" in
      desktop|plasma|bigscreen)
        # The desktop is Plasma Bigscreen, KDE's TV shell, as its own session
        # file runs it — "Switch to Desktop" lands here, as on a Steam Deck.
        # KWin gets the TV's card only; the couch user is denied the others
        # (udev rule below).
        ${lib.optionalString (cfg.display.gpuPciAddress != null) "export KWIN_DRM_DEVICES=${tvCard}"}
        ${pkgs.kdePackages.plasma-workspace}/libexec/plasma-dbus-run-session-if-needed \
          ${pkgs.kdePackages.plasma-bigscreen}/bin/plasma-bigscreen-wayland || true
        # Leaving the desktop is a log-out: the greeter, unless this was a
        # switch (then the switcher's display-manager restart follows).
        exit 0
        ;;
      ${lib.optionalString kodi.enable ''
      kodi|media)
        # Not exec: something has to run after Kodi exits.
        #
        # Kodi's power menu offers "Exit", and the wrapper logs back in, so
        # it would read "kodi" from the state file again and restart Kodi —
        # an inescapable loop on a machine whose only input device may be a
        # game controller. Dropping back to the gaming session on exit
        # mirrors what SteamOS does with its own mode switch, and leaves the
        # couch user somewhere they can navigate rather than staring at the
        # same screen they just tried to leave.
        #
        # Only rewritten when Kodi exits cleanly. A crash leaves the choice
        # alone, so the relogin brings Kodi back rather than silently
        # demoting the machine out of media mode because of a segfault.
        #
        # And only while the state file still says kodi. A SWITCH out of Kodi
        # (the "Desktop" favourite, `clanarchy-session-select desktop`) writes
        # the new mode first and then SIGTERMs Kodi, which shuts down cleanly
        # — so without this check the clean exit overwrote the mode just
        # chosen, and "go to the desktop" landed in Big Picture.
        if ${kodi.exe} ${kodi.arguments}; then
          # A switch (even one back to kodi) is not the user leaving Kodi —
          # see switchMarker.
          if [ ! -e ${switchMarker} ]; then
            case "$(cat ${stateFile} 2>/dev/null || true)" in
              kodi|media|tv|"") printf 'gamescope\n' > ${stateFile} ;;
            esac
          fi
          ${lib.optionalString cfg.crashLoop.enable
        # Clean exit, so the relogin that follows is expected and must
        # not be counted. Only on this branch — the `if` already
        # distinguishes a clean exit from a crash, and a crash has to
        # keep counting or Kodi could loop forever one abort at a time.
        "rm -f ${startLog} ${breakerNote}"}
        fi
        relogin
        ;;
    ''}
      *)
        /run/current-system/sw/bin/steam-gamescope || true
        relogin
        ;;
    esac
  '';

  # What the greeter lists: one entry per arm, and nothing else.
  #
  # With autologin each entry is the switcher — it records the mode, does the
  # GPU hold and restarts the display manager, whose autologin then starts
  # the arm exactly as at boot. So a pick in the greeter and a switch from
  # the sofa are one code path. (As any user but the couch user it cannot
  # write the state file and falls back to the greeter.) Without autologin
  # there is nothing to restart into, and the entry runs the wrapper itself.
  sessionEntries =
    {
      clanarchy-bigscreen = {
        name = "Bigscreen";
        mode = "desktop";
      };
      clanarchy-steam = {
        name = "Steam";
        mode = "gamescope";
      };
    }
    // lib.optionalAttrs kodi.enable {
      clanarchy-kodi = {
        name = "Kodi";
        mode = "kodi";
      };
    };
  sessions =
    (pkgs.symlinkJoin {
      name = "clanarchy-htpc-sessions";
      paths =
        lib.mapAttrsToList (id: e:
          pkgs.writeTextDir "share/wayland-sessions/${id}.desktop" ''
            [Desktop Entry]
            Name=${e.name}
            Exec=${
              if cfg.autologin.enable
              then "${sessionSelect}/bin/clanarchy-session-select ${e.mode}"
              else "${sessionRun} ${e.mode}"
            }
            Type=Application
          '')
        sessionEntries;
    }).overrideAttrs
    (_: {passthru.providedSessions = lib.attrNames sessionEntries;});

  # The switcher.  Accepts our own names plus the ones SteamOS uses, so the
  # same binary can back the `steamos-session-select` shim below.
  sessionSelect = pkgs.writeShellApplication {
    name = "clanarchy-session-select";
    # coreutils for touch/rm/sleep, procps for pkill. Not optional: this is
    # also invoked from clanarchy-session-request.service, whose PATH is
    # systemd's minimal one rather than a login shell's — and a missing pkill
    # would surface as a session that fails to switch, at runtime, with
    # shellcheck having had nothing to say about it.
    runtimeInputs = [pkgs.systemd pkgs.coreutils pkgs.procps];
    text = ''
      mode="''${1:-}"
      case "$mode" in
        gamescope|gamescope-wayland|steamos|gaming) mode=gamescope ;;
        desktop|niri|umbriel|plasma|plasma-wayland|plasma-x11|bigscreen|mediacenter) mode=desktop ;;
        ${lib.optionalString kodi.enable ''
        kodi|media|tv)                             mode=kodi ;;
      ''}
        logout)                                      mode=logout ;;
        *)
          echo "usage: clanarchy-session-select {gamescope|desktop${
        lib.optionalString kodi.enable "|kodi"
      }|logout}" >&2
          exit 2
          ;;
      esac

      # Log out: end the running arm and leave the greeter on screen. The
      # recorded mode stays, so the next boot comes back to it.
      if [ "$mode" = logout ]; then
        touch ${logoutMarker}
      ${lib.concatMapStrings (p: ''
          pkill -TERM -u ${cfg.user} -f ${lib.escapeShellArg p} 2>/dev/null || true
        '')
        sessionProcessPatterns}
        exit 0
      fi

      # The state dir is owned by the HTPC user (tmpfiles rule below), so
      # this deliberately does not need root.
      printf '%s\n' "$mode" > ${stateFile}

      ${lib.optionalString cfg.crashLoop.enable ''
        # A DELIBERATE SWITCH IS NOT A CRASH, and the breaker must not read it
        # as one. Without this, flipping between Big Picture and Kodi a few
        # times in an evening would spend the budget that exists for sessions
        # dying on their own, and the next real abort would demote on its
        # first occurrence.
        #
        # It also doubles as the reset: `clanarchy-session-select gamescope`
        # is how someone takes the machine back out of a demotion, so the
        # command that undoes the symptom has to clear the state behind it.
        rm -f ${startLog} ${breakerNote}
      ''}

      ${lib.optionalString (cfg.gpu.gamingHold.units != []) ''
        # ── Hold GPU compute off for the gaming session's duration ─────────
        #
        # Written BEFORE the display manager is restarted, so the card is
        # already free when the session comes up rather than racing it.
        #
        # Only what this stopped is started again — see heldMarker. Entering
        # the mode twice is idempotent: the second call finds the units
        # already inactive and leaves the marker as it is.
        # ONE STATEMENT PER UNIT, generated — not a shell loop over a list
        # that is already known at evaluation time.
        #
        # A shell `for` over an escaped one-element list expands to
        # `for unit in llama-swap.service`, which shellcheck rejects as
        # SC2043 ("this loop will only ever run once"), and
        # writeShellApplication turns that into a BUILD FAILURE. It took
        # `clan machines update ernst` down at build time — before activation,
        # so nothing was half-applied, but the deploy did not happen.
        if [ "$mode" = gamescope ]; then
        ${lib.concatMapStrings (u: ''
            if systemctl is-active --quiet ${lib.escapeShellArg u}; then
              systemctl stop ${lib.escapeShellArg u} || true
              touch ${heldMarker}
            fi
          '')
          cfg.gpu.gamingHold.units}
        elif [ -e ${heldMarker} ]; then
        ${lib.concatMapStrings (u: ''
            systemctl start ${lib.escapeShellArg u} || true
          '')
          cfg.gpu.gamingHold.units}
          rm -f ${heldMarker}
        fi
      ''}

      # ── TEAR THE OUTGOING COMPOSITOR DOWN EXPLICITLY ────────────────────
      #
      # Restarting the display manager is how SteamOS does it, and it is NOT
      # sufficient here. MEASURED on ernst 2026-10-13, switching gamescope ->
      # kodi: gamescope had reparented to PID 1, so it was no longer in the
      # session scope the restart tears down. It kept DRM master on the card,
      # Kodi could not acquire it, and FOUR `go` session scopes failed in a
      # row (406, 408, 410, 412) while the television carried on showing
      # Steam. The switch reported nothing: the mode file said `kodi`, the
      # display manager said `active`, and `clanarchy-session-select` had
      # already exited 0.
      #
      # It is also invisible to the crash-loop breaker, because a DELIBERATE
      # switch clears its counters a few lines above — so the one mechanism
      # that would have demoted a session that cannot start had just been
      # told this was fine.
      #
      # Killed BY NAME rather than by user, and that is what makes this safe
      # to run from inside the session being replaced: this script's own
      # cmdline matches none of these patterns, so it survives to reach the
      # restart below. `loginctl terminate-session` was tried first and does
      # NOT reach an orphan — the scope it would terminate is already gone.
      # Before the SIGTERM, so a Kodi that exits cleanly finds it — see
      # switchMarker.
      touch ${switchMarker} 2>/dev/null || true
      ${lib.concatMapStrings (p: ''
          pkill -TERM -u ${cfg.user} -f ${lib.escapeShellArg p} 2>/dev/null || true
        '')
        sessionProcessPatterns}

      # Give them a moment to release the card, then insist. A compositor that
      # ignores SIGTERM while holding KMS is the exact state that produced the
      # failure above, so this does not wait politely forever.
      for _ in 1 2 3 4 5 6; do
        still=0
      ${lib.concatMapStrings (p: ''
          pkill -0 -u ${cfg.user} -f ${lib.escapeShellArg p} 2>/dev/null && still=1
        '')
        sessionProcessPatterns}
        [ "$still" = 0 ] && break
        sleep 1
      done
      ${lib.concatMapStrings (p: ''
          pkill -KILL -u ${cfg.user} -f ${lib.escapeShellArg p} 2>/dev/null || true
        '')
        sessionProcessPatterns}

      # Now the restart recreates the session on a card nothing else holds.
      exec systemctl restart display-manager.service
    '';
  };

  # Ask for a switch instead of performing it — see requestFile for why a
  # program running inside the session it is about to end must not run the
  # switcher itself. The root listener (clanarchy-session-request.service)
  # validates the word and does the switch.
  sessionRequest = pkgs.writeShellApplication {
    name = "clanarchy-session-request";
    text = ''
      if [ $# -ne 1 ]; then
        echo "usage: clanarchy-session-request <mode>" >&2
        exit 2
      fi
      printf '%s\n' "$1" > ${requestFile}
    '';
  };

  # Zero-argument front ends to sessionRequest, for Kodi's favourites. Kodi's
  # System.Exec builtin takes one string and its argument splitting is
  # Kodi's business; a program with no arguments sidesteps it entirely.
  kodiSwitchers = {
    # "Desktop" is Plasma Bigscreen; it ships no app icon, so its splash
    # preview is the picture.
    # `priority`: Gaming Mode first, it is the switch the sofa uses.
    "Desktop" = {
      priority = 1;
      bin = pkgs.writeShellScriptBin "clanarchy-switch-to-desktop" ''
        exec ${lib.getExe sessionRequest} desktop
      '';
      thumb = "${pkgs.kdePackages.plasma-bigscreen}/share/plasma/look-and-feel/org.kde.plasma.bigscreen/contents/previews/splash.png";
    };
    "Gaming Mode" = {
      priority = 0;
      bin = pkgs.writeShellScriptBin "clanarchy-switch-to-gaming" ''
        exec ${lib.getExe sessionRequest} gamescope
      '';
      thumb = "${pkgs.steam-unwrapped}/share/icons/hicolor/256x256/apps/steam.png";
    };
  };

  # Steam's Big Picture "Switch to Desktop" button shells out to
  # `steamos-session-select`.  Provide it under that name so the in-UI
  # button works instead of only our own launcher.
  #
  # It REQUESTS the switch rather than running the switcher, like every
  # other in-session front end (see requestFile). Until 2026-12-23 it ran
  # `clanarchy-session-select` itself: as the couch user, from inside
  # Steam's process tree, so the switcher's own pkill of gamescope took
  # down Steam, the runtime's launcher service and with it this script,
  # before it reached `systemctl restart display-manager`.
  #
  # Steam's client runs in the Steam Runtime container since the 2026-12
  # client update, and reaches this as
  #   steam-runtime-launch-client --alongside-steam -- steamos-session-select <word>
  # The launcher service runs outside the container with the FHS env's PATH,
  # which includes /run/current-system/sw/bin. Verified on ernst 2026-12-23.
  steamosShim = pkgs.writeShellApplication {
    name = "steamos-session-select";
    text = ''
      # Steam passes "plasma" / "plasma-wayland" / "desktop" here; the
      # switcher (run by the root listener) maps them, and rejects words it
      # does not know. "Switch to Desktop" lands in Plasma Bigscreen, as on a
      # Steam Deck under Jovian (birte).
      exec ${lib.getExe sessionRequest} "''${1:-desktop}"
    '';
  };

  # Desktop-mode launcher for the trip back, so returning to Gaming Mode
  # doesn't require a terminal.
  returnLauncher = pkgs.makeDesktopItem {
    name = "clanarchy-return-to-gaming";
    desktopName = "Return to Gaming Mode";
    comment = "Restart into the Steam Big Picture session";
    icon = "steam";
    # A request, not the switcher: see steamosShim above.
    exec = "${lib.getExe sessionRequest} gamescope";
    categories = ["Game"];
  };

  # The same trip back, for the arm the machine actually boots into.
  #
  # The desktop had a launcher to reach Steam and none to reach the media client,
  # which is the default session — so from the desktop the only way back to
  # the thing this machine is mostly for was a terminal. Every arm reachable
  # from every other arm without one is the point of the switcher.
  mediaLauncher = pkgs.makeDesktopItem {
    name = "clanarchy-return-to-media";
    desktopName = "Return to Media Mode";
    comment = "Restart into the ${kodi.name} session";
    icon = "kodi";
    # A request, not the switcher: see steamosShim above.
    exec = "${lib.getExe sessionRequest} kodi";
    categories = ["AudioVideo"];
  };
in {
  imports = [
    ../desktop/plasma-bigscreen.nix
  ];

  options.clanarchy.roles.htpc = {
    enable = lib.mkEnableOption "HTPC role (Steam Big Picture, Kodi, and Plasma Bigscreen as the desktop, with runtime session switching)";

    user = lib.mkOption {
      type = lib.types.str;
      description = ''
        The couch user. Owns the session state directory and is the one
        permitted to restart the display manager, so it must be a real
        declared NixOS user.
      '';
      example = "htpc";
    };

    defaultSession = lib.mkOption {
      type = lib.types.enum ["gamescope" "desktop" "kodi"];
      default = "gamescope";
      description = ''
        Which session to land in when no choice has been made yet — i.e.
        first boot, and after `/persist` is reset. Deck-like behaviour is
        `gamescope`; `kodi` for a machine that is mostly for watching things;
        `desktop` (Plasma Bigscreen, KDE's TV shell) to land in the shell.

        `kodi` requires `clanarchy.desktop.kodi.enable`.
      '';
    };

    display.gpuVkDevice = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[0-9a-f]{4}:[0-9a-f]{4}");
      default = null;
      example = "1002:744c";
      description = ''
        PCI `vendor:device` ID of the TV's GPU, passed to gamescope as
        `--prefer-vk-device`. Read it with
        `cat /sys/bus/pci/devices/<gpuPciAddress>/{vendor,device}`.

        THIS IS THE ONLY THING THAT PICKS GAMESCOPE'S SCREEN. gamescope
        (3.17, `DRMBackend.cpp`) first chooses a Vulkan device and then
        opens THAT device's KMS node. Without a preference it takes the
        first device Mesa lists, and Mesa lists the firmware's boot GPU
        first. On ernst that is the iGPU (`boot_vga=1`), whose HDMI goes to
        the KVM. MEASURED 2026-12-23: Big Picture rendered at 2560x1440
        into the KVM, Steam's sound came out of the TV, and the TV showed
        the black kernel console.

        The udev rule below that denies the couch user every card but the
        TV's does NOT stop this. gamescope gets its card from logind
        (libseat `TakeDevice`), which opens it as root for any session on
        seat0, so file permissions never come into it. That rule only
        constrains Kodi, which opens cards itself.
      '';
    };

    display.gpuPciAddress = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "0000:03:00.0";
      description = ''
        PCI address of the GPU the TV hangs off.

        When set, the session waits for a connected connector on that card
        before starting a compositor, instead of starting one against a card
        with no output — which gamescope answers with a failed backend and a
        segfault, and which then drops the machine to a login screen it will
        never leave on its own.

        Find it with `lspci -D | grep VGA`, and confirm which card actually
        drives the TV with:

        ```
        for c in /sys/class/drm/card*-*/; do
          printf '%s %s\n' "$(basename "$c")" "$(cat "$c/status")"
        done
        ```

        Deliberately a PCI address and not a `cardN` name: numbering is not
        stable across kernel bumps, and on a two-GPU box a flip would point
        this at the wrong head.

        Leave null on a machine with a single GPU and a permanently attached
        display; the wait is then skipped entirely.
      '';
    };

    display.audioProfile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "output:hdmi-surround71-extra3";
      description = ''
        ALSA card profile to hold the TV's audio card on, or null to let
        WirePlumber choose.

        WHY THIS IS NOT COSMETIC. WirePlumber picks a profile from what the
        sink's EDID advertised AT PROBE TIME, and on an HDMI chain that is
        whatever the display claimed when the session started. Pick up a
        stereo profile and the consequences reach much further than channel
        count: Kodi enumerates that sink with
        `m_streamTypes : No passthrough capabilities` and NO bitstreaming is
        possible at all. Measured on ernst 2026-09-14 — the same sink
        reported no passthrough on `hdmi-stereo-extra3` and
        `STREAM_TYPE_AC3,STREAM_TYPE_EAC3,STREAM_TYPE_TRUEHD` on
        `hdmi-surround71-extra3`. Atmos rides in E-AC3, so the profile is
        what decides whether this machine can do Atmos.

        IT ALSO FAILS SILENTLY AND ASYMMETRICALLY. A wrong profile is not an
        error; it is a working stereo TV. And WirePlumber stores a manual
        choice in ~/.local/state/wireplumber, which IS persisted for the
        couch user — so fixing it once by hand looks permanent and then
        comes back stereo on the next fresh install, taking passthrough with
        it and giving no clue why.

        Changing the profile RENAMES THE SINK (`hdmi-stereo-extra3` ->
        `hdmi-surround71-extra3`), which dangles Kodi's stored
        `audiooutput.audiodevice`. Set both together — see
        machines/ernst/htpc.nix, where this option and the matching
        clanarchy.desktop.kodi.guiSettings entries are declared as one unit.

        The value is an ACP profile name as WirePlumber spells it. The
        `-extraN` suffix identifies the HDMI connector, so it is specific to
        which port the cable is in; `wpctl status` and
        `pw-dump | grep EnumProfile` list what a card actually offers, and
        `available=yes` on a surround profile depends on the EDID.
      '';
    };

    display.hdr.enable = lib.mkEnableOption ''
      HDR output in the gamescope session, via gamescope's `--hdr-enabled`.

      Off by default because it depends entirely on the panel: gamescope
      drives the display in an HDR colourspace and tone-maps SDR content up
      into it, which on a set that handles HDR badly looks worse than plain
      SDR, not better.

      It is not only for games. Without it the session is SDR, so HDR video
      played by the media client is delivered to an SDR output and comes out
      washed out — which is the usual reason a client is left force-
      transcoding HDR to SDR on the server instead of direct-playing it.
      Turning this on is what makes turning that off worthwhile
    '';

    gpu.gamingHold.units = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["llama-swap.service"];
      description = ''
        Units held STOPPED for as long as the gaming session is the selected
        mode, and started again when the mode changes away from it.

        WHY THIS IS NOT `gpu.preempt.units`.  That list is bounced once, at
        session start, and it is sized by the VRAM reserve: the reserve
        guarantees a compositor can keep its FRAMEBUFFER, which is what was
        measured (Kodi 326 MiB, Steam Big Picture ~1350).  A GAME needs
        gigabytes, and nothing in that arrangement reserves them.

        MEASURED on ernst 2026-10-13, mid-session: card 24560 MiB total,
        24075 used, 484 FREE — `qwen3.6-35b-a3b` resident at ~22.7 GiB
        alongside Big Picture's ~1.35.  The game had nothing to allocate from.
        Preempt could not have caught it: the session had been up for hours
        and the model loaded afterwards, which is exactly the case
        preempt-on-start-only excludes.

        WHY A HOLD IS SAFE HERE WHEN A BLANKET CONFLICT IS NOT.  The objection
        to "stop compute while a session exists" is that the session runs
        twenty-four hours a day.  That is true of the DEFAULT session, and
        ernst's default is `kodi` — so selecting `gamescope` is a deliberate,
        temporary act, and holding compute off for its duration is bounded by
        the person who chose it.

        THE COST, WHICH IS REAL AND WAS ACCEPTED.  While the hold is on,
        anything that wants inference gets connection refused: the Home
        Assistant conversation agent, mneme, Open WebUI, and Karakeep's
        auto-tagging — which has no backoff and will retry at roughly 60
        requests a minute (see containers/karakeep.nix).  Switching back to
        `kodi` or `desktop` restores them.
      '';
    };

    gpu.preempt.units = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["llama-swap.service"];
      description = ''
        Units bounced just before a session takes the card, so whatever VRAM
        they are holding is handed back first.

        WHY THIS EXISTS.  On a machine that both drives a television and runs
        GPU compute, the compute side will happily take the whole card — it
        has no idea a compositor needs a framebuffer on it.  When it does,
        gamescope's framebuffer pin returns ENOMEM and gamescope answers that
        by calling abort().  MEASURED on ernst 2026-10-09: nine aborts in
        eleven minutes, each one relogged in by the display manager, until a
        model's idle ttl expired and ended it without anyone intervening.

        ON SESSION START ONLY, and the distinction is the whole design.  The
        HTPC session is up twenty-four hours a day, so "stop the compute
        while a session exists" means "never run compute".  What a session
        start is, is the one moment the card's allocation is about to change
        and the compositor is not yet holding anything — so it is the cheapest
        possible moment to reclaim, and the only one that needs to.

        Steady-state coexistence is the job of the VRAM reserve
        (`clanarchy.local-ai`'s `vram.reserveMiB`), not of this list.

        Each unit is bounced with `try-restart`, NOT `restart`: a no-op on an
        inactive unit, so this neither starts compute that was deliberately
        off nor races its own startup at boot.
      '';
    };

    crashLoop = {
      enable = lib.mkEnableOption ''
        a circuit breaker that demotes the session instead of letting the
        display manager relogin a failing one forever

        The display manager's own `StartLimitBurst` does NOT cover this and
        cannot: a compositor that dies does not take the display manager with
        it. What happens instead is the wrapper's relogin starting the
        SESSION again (SDDM's `Relogin=true` before 2026-12), which only the
        session wrapper can see
      '';

      windowSec = lib.mkOption {
        type = lib.types.ints.positive;
        default = 600;
        description = ''
          Rolling window, in seconds, over which unexpected session starts
          are counted.
        '';
      };

      threshold = lib.mkOption {
        type = lib.types.ints.positive;
        default = 5;
        description = ''
          Unexpected starts within the window before the session is demoted.

          Sized against the incident it exists for: nine aborts across eleven
          minutes, some only six seconds apart, so five-in-ten-minutes fires
          about halfway through rather than after it has resolved itself.
          Deliberate mode switches do not count toward it — the switcher
          clears the counter — so this is reached only by sessions dying on
          their own.
        '';
      };

      fallbackChain = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["kodi" "desktop"];
        description = ''
          Modes to demote through, in order, each time the breaker trips.

          Order these by how little they ask of the machine, not by
          preference.  On ernst the first step is `kodi` for a measured
          reason: Kodi idles at 326 MiB of VRAM against Steam Big Picture's
          ~1350, so it is both navigable with a remote and the mode most
          likely to survive whatever just exhausted the card.

          At the end of the chain the session STOPS AND HOLDS rather than
          exiting, because exiting is what the display manager answers with
          another relogin. A couch user gets a message that stays on screen
          instead of a black flicker.
        '';
      };
    };

    controller.enable =
      lib.mkEnableOption ''
        wireless Xbox controller support — Bluetooth plus the xpadneo driver.

        Wired controllers already work without this: xpad is in-tree and
        `hardware.steam-hardware.enable` (which programs.steam brings in)
        ships the udev rules. This is for Xbox One S / Series pads over
        Bluetooth, which the in-tree driver handles poorly — xpadneo is what
        gives correct button mapping, rumble and battery reporting.

        Worth a deliberate look on a machine that is also a NAS: it puts a
        Bluetooth stack on the box, which is attack surface that was not
        there before. The radio is host hardware and the driver is a kernel
        module, so neither can live in a container — only the *use* of the
        controller does, via /dev/input

        This is the software half only, and it cannot conjure a working
        radio. ernst's onboard MediaTek MT7927 has no Bluetooth support on
        the current kernel and no firmware blob published, so a USB dongle
        (or a cable) is what actually carries a pad there — see
        docs/guides/htpc-controllers.md
      ''
      // {
        default = true;
      };

    autologin.enable = lib.mkEnableOption ''
      passwordless autologin for the couch user.

      Off by default, and worth a deliberate decision: on a machine that
      also serves a NAS, autologin means anyone with physical access lands
      in a logged-in session with that user's rights. Enable it for the
      living-room-appliance feel; leave it off to keep a login prompt in
      front of the array
    '';
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.defaultSession == "kodi" -> kodi.enable;
        message = ''
          clanarchy.roles.htpc.defaultSession = "kodi" requires
          clanarchy.desktop.kodi.enable = true — otherwise the
          machine boots into a session arm whose binary is not installed.
        '';
      }
      {
        # The switcher restarts greetd and relies on its initial_session.
        assertion = config.clanarchy.desktop.greeter.enable;
        message = "clanarchy.roles.htpc needs clanarchy.desktop.greeter.enable (greetd + noctalia-greeter).";
      }
      {
        # Steam and the gamescope session come from the shared module.
        assertion = config.clanarchy.desktop.gamescope.enable && config.clanarchy.desktop.gamescope.session.enable;
        message = "clanarchy.roles.htpc needs clanarchy.desktop.gamescope (with session.enable) for its gaming arm.";
      }
    ];

    # The display manager: greetd with noctalia-greeter, the fleet's
    # (modules/desktop/greeter.nix); SDDM until 2026-12. Autologin is greetd's
    # initial_session (below); the relogin SDDM did is the session wrapper's
    # now (`relogin` in sessionRun). Enabled by the machine; asserted above.

    # The desktop arm: Plasma Bigscreen, a session the wrapper runs. It was
    # the Umbriel desktop (touch flavour) until 2026-12, and Plasma, niri and
    # Plasma again before that; Bigscreen is what a TV wants and what birte's
    # "Switch to Desktop" opens too. No lock and no screen-off in it
    # (modules/desktop/plasma-bigscreen.nix): on a TV a blanked output is a
    # trap — picking the HDMI input with the TV's remote is not input to
    # ernst, so nothing would ever wake it (hit 2026-11-04).
    clanarchy.desktop.plasmaBigscreen.enable = true;

    # Hand the couch session exactly one GPU: the TV's.
    #
    # FOR KODI ONLY. gamescope gets its card from logind, not from open(),
    # so these permissions never reach it; `display.gpuVkDevice` is what
    # pins gamescope (see that option, 2026-12-23).
    #
    # Kodi's GBM backend has no device selection. It opens DRM cards in
    # enumeration order and keeps the first with a *connected* connector —
    # `KODI_GBM_DEVICE` does not exist in Kodi 21 (set it and the binary never
    # reads it), and `videoscreen.monitor` is consulted only after a card has
    # already been opened. On a two-GPU box that means it takes whichever card
    # the kernel happened to probe first. On ernst that is the iGPU, whose
    # HDMI-A-2 is permanently connected to the Comet KVM, so Kodi rendered a
    # 2560x1440 picture into the KVM while the TV stayed black.
    #
    # Since the mechanism cannot be told which card to use, it is told which
    # cards it may open. Deny every DRM card node to the session user, then
    # re-allow the one the TV hangs off — so Kodi's open() fails on everything
    # else and its loop walks on to the right card by itself. Written as
    # deny-then-allow rather than naming the iGPU, so a third GPU appearing
    # later is excluded by default instead of silently becoming a candidate.
    #
    # Both halves are needed, because the couch user reaches a card two ways:
    #   TAG-="uaccess"   stops systemd-logind granting a per-session ACL
    #   GROUP="root"     stops the `video` group membership granting it
    # Removing only one leaves access intact — verified on ernst 2026-09-04,
    # where dropping uaccess alone still left `user:go:rw-` on the node.
    #
    # Scoped to `card[0-9]*`, the KMS nodes. Render nodes (`renderD*`) are
    # deliberately untouched: that is how the Jellyfin container reaches the
    # iGPU for VAAPI (machines/ernst/containers/jellyfin.nix) and how ROCm
    # reaches the dGPU. This restricts who may *drive a display*, not who may
    # compute.
    #
    # ITS OWN FILE, SORTED BETWEEN 70-uaccess AND 71-seat, and not
    # `extraRules` (99-local.rules). systemd's 70-uaccess.rules tags every
    # card `uaccess`, and 73-seat-late.rules then queues the builtin that
    # grants the active session user an ACL. Stripping the tag in 99 came
    # after that grant was already queued, so any udev event on the iGPU's
    # card while the couch user was logged in (every deploy triggers one)
    # handed them `user:go:rw-` on it anyway. Nothing ever revokes such an
    # ACL. MEASURED on ernst 2026-12-23: card2 was group root as intended
    # and still carried that ACL, with `uaccess` in its sticky TAGS but not
    # in CURRENT_TAGS. Here the tag is gone before 71/73 look for it, so the
    # builtin is never queued. DRM cards keep `seat`/`master-of-seat`, which
    # 71-seat.rules adds by subsystem on its own line. ID_PATH already
    # exists here, from 60-drm.rules.
    services.udev.packages = lib.mkIf (cfg.display.gpuPciAddress != null) [
      (pkgs.writeTextFile {
        name = "clanarchy-couch-gpu-udev-rules";
        destination = "/lib/udev/rules.d/70-zz-clanarchy-couch-gpu.rules";
        text = ''
          SUBSYSTEM=="drm", KERNEL=="card[0-9]*", TAG-="uaccess", GROUP="root", MODE="0660"
          SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ENV{ID_PATH}=="pci-${cfg.display.gpuPciAddress}", TAG+="uaccess", GROUP="video", MODE="0660", SYMLINK+="${lib.removePrefix "/dev/" tvCard}"
        '';
      })
    ];

    # Make the TV's HDMI audio the default sink — see tvAudioNodeMatch above.
    #
    # A priority bump rather than a hardcoded default: WirePlumber picks the
    # highest-priority *available* sink, so if the TV is off at login and its
    # sink is absent, this degrades to the iGPU rather than to silence, and
    # snaps back when the TV returns. Naming one node as "the" default cannot
    # do that.
    #
    # It also stays out of the user's way. An explicit choice in System
    # Settings is stored in ~/.local/state/wireplumber (persisted for the
    # couch user) and still wins over priority — this only decides what
    # happens when nobody has chosen, which includes every fresh install.
    #
    # ── AND HEADROOM, BECAUSE THE BUFFER RAN DRY ──────────────────────────────
    #
    # MEASURED on ernst 2026-11-18 during a film (Jellyfin, Kodi), with the
    # short audio dropouts audible: pw-top showed ERR=502 on this sink, and
    # the ALSA status of hw:1,3 had `delay: 518` out of a 32768-frame buffer
    # — about 10 ms of audio queued ahead of the hardware.  The node ran
    # with `api.alsa.headroom = "0"` at a 512-frame quantum.  PipeWire fills
    # an HDMI device by timer, not by interrupt, so with no headroom any
    # wake-up that lands late lets the device play out what is there and
    # then underrun: an xrun, heard as a short gap.
    #
    # NOT CPU starvation, checked at the same time: PipeWire's data-loop
    # threads were SCHED_RR priority 20 (rtkit is active), and the load
    # average was 8 on 32 cores — llama-server's 400% was on otherwise idle
    # cores.  Deprioritising it would have fixed nothing.
    #
    # 1024 frames is ~21 ms at 48 kHz: invisible to A/V sync, which Kodi
    # computes from the latency the sink reports, and enough to ride out a
    # late wake-up.  Applied when the node is created, so it needs the TV's
    # sink to reappear (TV off/on) or WirePlumber restarted.
    #
    # VERIFY: during a film, `pw-top` ERR on this node stays flat, and
    # /proc/asound/card1/pcm3p/sub0/status shows `delay` well above 1024.
    #
    # RAISED TO 4096 (2026-11-24), because headroom is counted in FRAMES and
    # TrueHD runs the sink at 192 kHz. 1024 frames is 21 ms at 48 kHz but only
    # 5.3 ms at 192 kHz. MEASURED during a TrueHD Atmos film, stuttering
    # audibly: device correctly opened 8 ch / 192 kHz (HBR), quantum 4096
    # (21 ms), ALSA `delay: 3204` (17 ms) with `avail_max` 29564 of 32768,
    # i.e. less buffered than one wake-up interval, and ERR climbing 461 -> 463
    # in 2 s. E-AC3 (also 192 kHz, 2 ch) on the same evening stayed flat, so
    # the margin only fails for the heaviest stream. 4096 is 21 ms at 192 kHz
    # (one full quantum) and 85 ms at 48 kHz; Kodi compensates lip sync from
    # the latency the sink reports.
    #
    # ── AND IRQ SCHEDULING, BECAUSE HEADROOM 4096 STILL RAN DRY ──────────────
    #
    # MEASURED on ernst 2026-11-30, TrueHD Atmos 7.1 passthrough (IEC958 HBR,
    # 8 ch / 192 kHz), headroom 4096 live: ERR on this sink climbed ~1/s
    # (398 -> 419 in 15 s), ALSA `delay` swung 441..8566 frames, `avail_max`
    # 32618 of 32768 — the buffer emptied while Kodi's own stream showed
    # ERR 0. Timer-based scheduling (tsched) cannot keep this device fed at
    # 192 kHz, whatever the headroom.
    # Same film, same minute, with the three keys below applied at runtime:
    # ERR 0 for the whole sample, `delay` steady 6800..8500 frames
    # (35-44 ms), period 2048 x 8 = buffer 16384, and smooth by ear. 5.1 AC3
    # (48 kHz) was never affected. Applied when the node is created (see
    # above).
    services.pipewire.wireplumber.extraConfig."51-htpc-tv-audio" = lib.mkIf (cfg.display.gpuPciAddress != null) {
      "monitor.alsa.rules" = [
        {
          matches = [{"node.name" = tvAudioNodeMatch;}];
          actions.update-props = {
            "priority.session" = 2000;
            "priority.driver" = 2000;
            "api.alsa.headroom" = 4096;
            "api.alsa.disable-tsched" = true;
            "api.alsa.period-size" = 2048;
            "api.alsa.period-num" = 8;
          };
        }
      ];
    };

    # ── AND A FLOOR UNDER THE QUANTUM, BECAUSE HEADROOM ALONE DID NOT DO IT ───
    #
    # The headroom above (#469) was live — pw-dump showed it on the node — and
    # the film on 2026-11-18 evening (20:19–21:13) still had many short
    # dropouts. That film was AC3 5.1 sent as PASSTHROUGH (kodi.log:
    # "pass-through", and ac3transcode is on, so most multichannel audio goes
    # out as an IEC958 bitstream). A late cycle there is not a click: it
    # breaks an AC3 frame and the TV mutes until it resyncs, which is the
    # "short outage" heard.
    #
    # Why the graph ran at 512 at all: Kodi asks for ~800 frames, and
    # PipeWire rounds a latency request DOWN to a power of two. With the
    # shipped min-quantum of 32 nothing stops that, so the HDMI sink was
    # woken every 10.7 ms with ~10 ms queued (the measurement above).
    #
    # 1024 (21 ms) is the floor for the whole graph. That costs nothing on a
    # TV: Kodi derives A/V sync from the latency the sink reports, and 21 ms
    # is below what a game in the gamescope session can perceive.
    #
    # NOT MEASURED BEFORE THE CHANGE — a test play was declined, so this is
    # the most likely cause, not a proven one. VERIFY during a passthrough
    # film: `pw-top` shows QUANT 1024 (or more) on the sink and ERR stays
    # flat. If ERR still climbs, the next step is Kodi's passthrough device on
    # ALSA directly instead of PipeWire.
    services.pipewire.extraConfig.pipewire."51-htpc-min-quantum" = lib.mkIf (cfg.display.gpuPciAddress != null) {
      "context.properties"."default.clock.min-quantum" = 1024;
    };

    # Hold the TV's audio card on one profile — see display.audioProfile
    # for why this is the setting that decides whether passthrough exists.
    #
    # A DEVICE rule, not a node rule, which is why it cannot join the block
    # above: profiles belong to the card, and the nodes that block matches are
    # what a profile produces.
    #
    # `api.acp.auto-profile = false` is half the fix and the easy half to
    # miss. Without it ACP keeps re-choosing on its own whenever the EDID
    # changes underneath it — which on a chain with an HDMI switch in it means
    # every time the TV is turned off and on again.
    #
    # Verified on ernst 2026-09-14 rather than assumed: the card was forced to
    # `hdmi-stereo-extra3`, the session restarted, and it came up on
    # `hdmi-surround71-extra3`.
    services.pipewire.wireplumber.extraConfig."52-htpc-tv-audio-profile" = lib.mkIf (cfg.display.gpuPciAddress != null && cfg.display.audioProfile != null) {
      "monitor.alsa.rules" = [
        {
          matches = [{"device.name" = tvAudioCardName;}];
          actions.update-props = {
            "api.acp.auto-profile" = false;
            "device.profile" = cfg.display.audioProfile;
          };
        }
      ];
    };

    # Wireless controller support.
    #
    # xpadneo is a kernel module and the radio is host hardware; every arm
    # (Steam, Kodi, Bigscreen, the desktop) reads the resulting evdev node.
    hardware.bluetooth = lib.mkIf cfg.controller.enable {
      enable = true;
      # A TV appliance should not need someone to run `bluetoothctl power on`
      # after every reboot before the pad works.
      powerOnBoot = true;
    };

    hardware.xpadneo.enable = lib.mkIf cfg.controller.enable true;

    # Steam, Proton-GE, the gamescope session and the library under
    # /srv/games are clanarchy.desktop.gamescope, enabled by the machine
    # (machines/ernst/htpc.nix). This role adds the couch user's library
    # entries, and so names that user as the one whose shortcuts.vdf is merged.
    # This role ships its own steamos-session-select (the switcher).
    clanarchy.desktop.gamescope.session.desktopSwitch.enable = false;

    clanarchy.gaming = {
      user = cfg.user;

      # A "Media Mode" entry, which is not the client but the SWITCH to its
      # session arm: before it, the only way from Big Picture into Kodi was
      # `clanarchy-session-select kodi` over SSH. It writes a request and
      # exits; gamescope is torn down from outside (see requestFile). The
      # client's own entry (and its removal) is modules/desktop/kodi.nix's.
      # Steam keeps non-Steam shortcuts in a binary blob under a directory
      # named after the account's steamid — unknowable at build time — so this
      # is a runtime merge; modules/gaming-shortcuts.nix has the detail.
      #
      # "Desktop Mode" is the same kind of entry for Plasma Bigscreen. Steam's
      # own Power → "Switch to Desktop" is Steam's code path, and it changes
      # with Steam: on 2026-12-23, after that morning's client update, it did
      # nothing at all on ernst — no log line, no helper run, the TV stuck in
      # Big Picture. A library entry runs our command whatever Steam does.
      shortcuts =
        lib.optional kodi.enable {
          name = "Media Mode";
          exe = "/run/current-system/sw/bin/clanarchy-session-request";
          arguments = "kodi";
          tags = ["Media"];
          icon =
            if kodi.steamArtwork == null
            then null
            else kodi.steamArtwork.icon;
          coverArt =
            if kodi.steamArtwork == null
            then null
            else kodi.steamArtwork.cover;
        }
        ++ [
          {
            name = "Desktop Mode";
            exe = "/run/current-system/sw/bin/clanarchy-session-request";
            arguments = "desktop";
            tags = ["Media"];
            icon = kodiSwitchers."Desktop".thumb;
          }
        ];
    };

    # The session switches in Kodi's Favourites (see kodiSwitchers).
    clanarchy.desktop.kodi.favourites =
      lib.mapAttrs (_: f: {
        command = "/run/current-system/sw/bin/${f.bin.name}";
        inherit (f) thumb priority;
      })
      kodiSwitchers;
    # "Bigscreen" was a favourite until Bigscreen became the desktop
    # (2026-12); its command no longer exists.
    clanarchy.desktop.kodi.removedFavourites = ["Bigscreen"];

    # nixpkgs builds the launcher as
    #   gamescope --steam ${args} -- steam ${steamArgs}
    # so this lands before the `--`, i.e. as a gamescope flag rather than a
    # Steam one. See programs/steam.nix in nixpkgs.
    programs.steam.gamescopeSession.args =
      lib.optional cfg.display.hdr.enable "--hdr-enabled"
      ++ lib.optionals (cfg.display.gpuVkDevice != null) ["--prefer-vk-device" cfg.display.gpuVkDevice];

    # HDR for the GAMES, not just the compositor. `--hdr-enabled` puts the
    # output in HDR, but a game only renders HDR if its swapchain can ask
    # for an HDR colour space. Under gamescope that takes the gamescope WSI
    # Vulkan layer (ENABLE_GAMESCOPE_WSI) and, for D3D titles through
    # Proton, DXVK_HDR. Without them, HDR-capable games offer no HDR toggle
    # and are tone-mapped up from SDR like everything else.
    #
    # 64-bit layer only: Proton's DXVK for current titles (Anno 117 on
    # ernst) is 64-bit. A 32-bit game would need pkgsi686Linux.gamescope-wsi
    # in extraPackages32.
    programs.steam.gamescopeSession.env = lib.mkIf cfg.display.hdr.enable {
      DXVK_HDR = "1";
      ENABLE_GAMESCOPE_WSI = "1";
    };
    hardware.graphics.extraPackages = lib.mkIf cfg.display.hdr.enable [pkgs.gamescope-wsi];

    # Steam and Proton are unfree, and on ernst nothing else allows that:
    # clan.nix's pkgsForSystem sets `allowUnfree` but never reaches a
    # deployed machine, and the laptops' blanket `allowUnfree` is set per
    # machine, not here.
    #
    # A predicate rather than a blanket `allowUnfree`: this role is expected
    # to land on otherwise-headless boxes (ernst fronts the NAS array), and
    # "we needed Steam" shouldn't quietly open the whole machine to unfree
    # packages.  Extend the list when a genuinely required package is
    # rejected, rather than widening to allowUnfree.
    nixpkgs.config.allowUnfreePredicate = pkg:
      builtins.elem (lib.getName pkg) [
        "steam"
        "steam-unwrapped"
        "steam-original"
        "steam-run"
        "steam-jupiter-unwrapped"
        "proton-ge-bin"

        # Not an HTPC package: machines/ernst/disc-rip.nix (DVD/Blu-ray remux).
        # Here because a second allowUnfreePredicate would REPLACE this one,
        # not merge with it.
        "makemkv"

        # Not an HTPC package either: the monitoring service's `hba` exporter
        # on ernst (reads the SAS HBA's temperature).
        "storcli"

        # NO "osmc-skin" ENTRY. It was here for the CC-BY-NC-SA clause while
        # this role shipped that skin; the skin was removed 2026-09-07 (see
        # clanarchy.desktop.kodi.addons) and the exemption went with it. Do not re-add
        # one without re-adding the package — an unfree allowance for
        # something nothing builds is a permission nobody can account for.
      ];

    # ── The desktop's apps: a TV's, not an office's ──────────────────────────
    # plasma6 switches on KDE PIM (KMail, Kontact, Merkuro, Akonadi) and
    # installs a document viewer, an editor, a help centre and an RDP server.
    # None of that is for a sofa, and each is a tile in Bigscreen's app grid.
    # Live TV, the Mediatheken, discs and the library are Kodi's job (pvr-hts
    # against Tvheadend, disc-rip into the library) — one tile away, "Return
    # to Media Mode" — so no second, mouse-driven TV program is installed.
    # Here and not in modules/desktop/plasma-bigscreen.nix: birte's desktop
    # mode is a handheld's, where a text editor is not out of place.
    # The TV apps themselves are in environment.systemPackages, below.
    programs.kde-pim.enable = lib.mkForce false;
    environment.plasma6.excludePackages = with pkgs.kdePackages; [
      elisa
      okular
      kate
      ktexteditor
      khelpcenter
      krdp
      # Pointer-and-keyboard programs: nothing a remote or a pad can drive,
      # and the machine is administered over ssh.
      dolphin
      dolphin-plugins
      baloo-widgets
      konsole
      gwenview
      ark
      spectacle
    ];

    # KDE Connect, daemon included. Bigscreen's settings and indicator only
    # carry the QML side (plasma-bigscreen.nix), so without this they said
    # "no devices found" and no phone could see the machine ("error
    # activating kdeconnectd", 2026-12-05). Opens 1714-1764 tcp+udp. The
    # daemon starts by XDG autostart, i.e. in the desktop only — not under
    # gamescope or Kodi. No Valent here to fight over the port.
    #
    # THE DAEMON IS HALF OF IT. Pairing runs backwards — the phone announces
    # itself by UDP and THIS machine opens the TCP connection to the phone —
    # and discovery is a broadcast, which stops at the VLAN. So a machine on
    # another VLAN than the phone needs (1) a rule on the router letting it
    # open 1714-1764/tcp towards the phone's network and (2) the phone adding
    # it by IP once. Without (1) everything here is up and the list stays
    # empty (ernst, 2026-12-05; docs/ledger.md has the rule).
    programs.kdeconnect.enable = true;

    # The greeter's list: Bigscreen, Kodi, Steam — the three arms, by name.
    #
    # mkForce and the extraSetup below, because the list is otherwise whatever
    # happens to ship a .desktop file: plasma6 registers "Plasma (Wayland)"
    # (a desktop nobody set up here), Bigscreen and Steam register sessions
    # that bypass the wrapper (no TV wait, no GPU preempt, every card handed
    # to KWin), and the Kodi package drops "Kodi" and "Kodi on GBM" into the
    # system profile. The greeter reads both places off XDG_DATA_DIRS. Seven
    # entries, four of them traps — hit 2026-12-05.
    services.displayManager.sessionPackages = lib.mkForce [sessions];
    services.displayManager.defaultSession =
      {
        desktop = "clanarchy-bigscreen";
        gamescope = "clanarchy-steam";
        kodi = "clanarchy-kodi";
      }.${
        cfg.defaultSession
      };
    environment.extraSetup = ''
      rm -rf "$out/share/wayland-sessions" "$out/share/xsessions"
    '';

    # No password for the couch user AT THE GREETER, when autologin is on.
    # The same decision as autologin, not a second one: whoever can reach
    # the TV already gets this session by power-cycling the machine. Only in
    # greetd's PAM stack — ssh, sudo and the lock screen are untouched — and
    # only for this user; `admin` still types a password. Without it a
    # logged-out TV needs a keyboard and a password that exists only as a
    # hash in clan vars.
    security.pam.services.greetd.rules.auth.clanarchy-couch-user = lib.mkIf cfg.autologin.enable {
      order = 10000; # before `substack login` (10100)
      control = "sufficient";
      modulePath = "${pkgs.pam}/lib/security/pam_succeed_if.so";
      args = ["user" "=" cfg.user "quiet"];
    };
    # The greeter refuses to submit an empty password field otherwise.
    services.displayManager.noctalia-greeter.settings.auth.allow_empty_password =
      lib.mkIf cfg.autologin.enable true;

    # Autologin: greetd runs this once per start of the display manager —
    # at boot, and at every switch (the switcher restarts it) or relogin.
    services.greetd.settings.initial_session = lib.mkIf cfg.autologin.enable {
      user = cfg.user;
      command = "${sessionRun}";
    };

    # A "wayland" logind session, as SDDM opened one. greetd's autologin
    # passes no environment, so pam_systemd would register the session as
    # type "tty": wlroots does not mind (Umbriel autologs in like that on the
    # laptops), but KWin — the Bigscreen arm — looks for the active
    # *graphical* session on the seat and found none in the nspawn attempt
    # (modules/desktop/plasma-bigscreen.nix). pam_env before `login`'s stack,
    # so the variable is in place when pam_systemd opens the session; the
    # greeter's own sessions say wayland anyway.
    security.pam.services.greetd.rules.session.clanarchy-session-type = {
      order = 10000;
      control = "required";
      modulePath = "${pkgs.pam}/lib/security/pam_env.so";
      args = [
        "conffile=${pkgs.writeText "greetd-session-type.conf" "XDG_SESSION_TYPE DEFAULT=wayland\n"}"
        "readenv=0"
      ];
    };

    # Tear the couch user's session down completely when the display manager
    # stops, rather than leaving its systemd --user manager behind.
    #
    # Switching arms restarts the display manager, but logind keeps
    # `user@<uid>` and everything under it alive across that — pipewire,
    # wireplumber, the xdg portals. After enough switches those services are
    # bound to sessions that no longer exist, and the next login inherits the
    # wreckage. Seen on ernst 2026-09-04 after an afternoon of switching:
    #
    #   startplasma-wayland    running, no children, blocked on a futex
    #   sddm-helper            Failed to take control of "/dev/tty1": EPERM
    #   wireplumber            listen(): Address already in use
    #
    # `startplasma` wedged while holding /dev/tty1, so every following
    # autologin failed to take the VT and SDDM's relogin loop simply spun —
    # roughly 1400 sessions before it was noticed. From the sofa that looks
    # like "switching to desktop hangs", with nothing on screen to say why.
    #
    # ExecStopPost rather than logind's KillUserProcesses: this is scoped to
    # the couch user on a machine whose display manager is restarted as a
    # matter of routine, and it leaves SSH sessions and the server side of
    # this box alone. The couch account has nothing that should outlive a
    # deliberate session switch.
    #
    # On `greetd`, not `display-manager`: the latter is only an alias of
    # greetd.service, and settings declared under the alias never reached the
    # unit (MEASURED 2026-12-05: no ExecStopPost in `systemctl cat greetd`).
    systemd.services.greetd.serviceConfig.ExecStopPost = [
      "${pkgs.systemd}/bin/loginctl terminate-user ${cfg.user}"
    ];

    # greetd as Type=simple, not nixpkgs' Type=idle.
    #
    # Idle makes systemd hold every process of the unit back until the job
    # queue is empty, for at most 5 s plus a 1 s grace. That covers this
    # ExecStopPost too, and a session switch is a `restart`, whose own job
    # is in the queue the whole time. So every switch waited the full 6 s
    # before the terminate-user above even ran. MEASURED on ernst
    # 2026-12-23: greetd's stop took 5.4–6.6 s on every switch since
    # 2026-12-05 (when the ExecStopPost was added), with only a
    # not-yet-exec'd `(loginctl)` in the cgroup. The same ExecStopPost in a
    # transient unit, with one other job queued, took 9527 ms as Type=idle
    # and 39 ms as Type=simple.
    #
    # Idle exists to keep boot messages from scribbling over a text
    # greeter on tty1. Here the session takes the VT in graphics mode
    # (gamescope, Kodi on GBM, KWin), so there is nothing for it to protect.
    systemd.services.greetd.serviceConfig.Type = lib.mkForce "simple";

    # Make "once per start of the display manager" true. greetd runs
    # initial_session once per BOOT: it leaves /run/greetd.run behind and
    # skips the autologin while that exists. So a restart — every switch,
    # every relogin — came up on the greeter instead of in the chosen arm
    # (MEASURED on ernst 2026-12-05, `clanarchy-session-select desktop`).
    # A session that merely ends does not restart greetd, so logging out of
    # the desktop still lands on the greeter.
    systemd.services.greetd.serviceConfig.ExecStartPre = lib.mkIf cfg.autologin.enable [
      "${pkgs.coreutils}/bin/rm -f /run/greetd.run"
    ];

    # Autologin again when a session ends — the wrapper's `relogin`, see the
    # header. Under SDDM this was `Relogin=true`, and its reason still holds:
    # without it any session exit, a crash or Steam's own "Exit" item, parks
    # the TV on a login form nobody in the living room has a keyboard for.
    # Found on ernst 2026-08-19: autologin had worked, the session died
    # against a dark TV, and the greeter sat on tty1 for hours. Paired with
    # waitForDisplay above, which keeps this from becoming a hot
    # crash-relogin loop while the TV is off.

    # The media client is installed system-wide (not just into the session)
    # so it shows up in the desktop's launcher too, and so `clanarchy.desktop.kodi.exe` can
    # be a stable /run/current-system/sw/bin path rather than a store path
    # that moves on every rebuild.
    #
    # Getting it into *Big Picture* is a separate job — see the shortcuts
    # wiring under clanarchy.gaming above.  This used to be a documented
    # manual step (Library → Add a Non-Steam Game, once, by hand); it is now
    # declared, which also means it comes back on its own after an
    # impermanence rollback wipes the Steam config.
    environment.systemPackages =
      [
        sessionSelect
        sessionRequest
        steamosShim
        returnLauncher
        pkgs.jellyfin-desktop
        # YouTube's own TV interface (Leanback) in a window, made for a remote
        # or a pad — to compare with the YouTube add-on in Kodi. Everything
        # here has to be drivable that way; FreeTube was tried on paper and
        # left out for being a mouse program.
        pkgs.vacuum-tube
        # Game streaming from another PC (Sunshine / GameStream), driven
        # with a pad. No Stremio: the program is legal, but what it is
        # actually used for is third-party add-ons that stream from torrents
        # — which in Germany means uploading, and warning letters. With only
        # its official add-ons it offers nothing Kodi does not.
        pkgs.moonlight-qt
      ]
      ++ lib.optional kodi.enable mediaLauncher
      ++ lib.optionals kodi.enable (map (f: f.bin) (lib.attrValues kodiSwitchers));

    # Owned by the couch user so switching needs no privilege escalation.
    #
    # The *file* is declared too, not just the directory, and that is the whole
    # point of the second rule. The switcher is a shell redirect into an
    # existing path, so whoever creates the file first owns it — and running
    # `clanarchy-session-select` once as root over SSH (the obvious thing to do
    # when the TV is unreachable) leaves behind a root-owned `current` that the
    # couch user can no longer write. The symptom is bad: every later switch
    # from the sofa dies with "Permission denied" before it reaches the
    # display-manager restart, so the Return to Gaming Mode launcher silently
    # does nothing at all. Hit on ernst 2026-09-04, by exactly that route.
    #
    # `f` seeds it with the configured default when absent; `z` re-asserts
    # ownership on every boot, which is what actually repairs the root-owned
    # case rather than merely avoiding it.
    systemd.tmpfiles.rules =
      [
        "d ${stateDir} 0755 ${cfg.user} ${config.users.users.${cfg.user}.group} -"
        "f ${stateFile} 0644 ${cfg.user} ${config.users.users.${cfg.user}.group} - ${cfg.defaultSession}"
        "z ${stateFile} 0644 ${cfg.user} ${config.users.users.${cfg.user}.group} -"
      ]
      # The breaker's and the switch/log-out markers' working directory. Only
      # the directory is declared: the files inside it are created on demand
      # and are meaningless when absent, so there is no equivalent of the `f`
      # seed above — and on tmpfs the whole thing is recreated each boot,
      # which is the reset.
      ++ ["d ${runDir} 0755 ${cfg.user} ${config.users.users.${cfg.user}.group} -"];

    # Survive impermanence rollback, so the machine comes back up in the
    # session it was left in.
    environment.persistence."/persist".directories =
      [
        stateDir
      ]
      # Controller pairings. This machine rolls its root back on every boot, so
      # without persisting them the pad would have to be re-paired after each
      # reboot — exactly the papercut impermanence is meant to make you notice
      # once and then fix for good.
      ++ lib.optional cfg.controller.enable "/var/lib/bluetooth";

    # ── HAND THE CARD BACK BEFORE A COMPOSITOR WANTS IT ──────────────────
    #
    # The counterpart to the VRAM reserve in @clanarchy/local-ai. The reserve
    # keeps a model from ever being sized into the session's framebuffer; this
    # deals with the memory a model is holding RIGHT NOW, at the one instant
    # the session is about to need it.
    #
    # Root, because it bounces system units; the couch user reaches it through
    # the polkit grant on `manageableUnits`, which buys them "ask the host to
    # bounce the inference server" and nothing else — the unit list is fixed at
    # build time, so there is no argument to abuse.
    # Re-apply the gaming hold at boot and on every session restart.
    #
    # The switcher stops the units when the mode is selected, but a reboot
    # starts everything `multi-user.target` wants — including the compute that
    # the selected mode says must stay down. This closes that gap.
    #
    # `wantedBy = display-manager.service`, NOT `multi-user.target`, for the
    # reason spelled out on clanarchy-gpu-preempt below: `switch-to-configuration`
    # starts every inactive unit wanted by an already-active target, so
    # `multi-user.target` here would mean every deploy re-evaluated the hold —
    # harmless when gamescope is selected and a surprise stop when it is not.
    #
    # Ordered after the units it stops, so activation cannot queue this
    # alongside the system's own restart of the same unit and have systemd
    # cancel one of the two jobs.
    systemd.services.clanarchy-gaming-hold = lib.mkIf (cfg.gpu.gamingHold.units != []) {
      description = "Hold GPU compute off while the gaming session is selected";
      wantedBy = ["display-manager.service"];
      before = ["display-manager.service"];
      after = ["local-fs.target"] ++ cfg.gpu.gamingHold.units;

      serviceConfig = {
        Type = "oneshot";
        # Re-runnable, same reasoning as the preempt unit: a session restart
        # must be able to call this again, and a unit left "active (exited)"
        # would silently do nothing from the second call onwards.
        RemainAfterExit = false;
      };
      path = [pkgs.systemd pkgs.coreutils];
      script = ''
        mode=$(cat ${stateFile} 2>/dev/null || echo ${lib.escapeShellArg cfg.defaultSession})
        [ "$mode" = gamescope ] || exit 0
        ${lib.concatMapStrings (u: ''
            if systemctl is-active --quiet ${lib.escapeShellArg u}; then
              systemctl stop ${lib.escapeShellArg u} || true
              touch ${heldMarker}
            fi
          '')
          cfg.gpu.gamingHold.units}
      '';
    };

    systemd.services.clanarchy-gpu-preempt = lib.mkIf (cfg.gpu.preempt.units != []) {
      description = "Reclaim GPU memory before the session starts";

      # Nearly the wiring of clanarchy-steam-shortcuts in
      # modules/gaming-shortcuts.nix, with ONE deliberate difference:
      # `multi-user.target` is NOT in the list.
      #
      # Its siblings can afford it because they are cheap and idempotent —
      # rewriting a shortcuts file, repairing a Kodi setting. This one
      # bounces the inference server, and `switch-to-configuration` starts
      # every inactive unit wanted by an already-active target, so
      # `multi-user.target` here meant EVERY DEPLOY evicted whatever model
      # was resident. MEASURED on ernst 2026-10-12, where it also fired the
      # gate handover mid-activation and failed the switch (see the note on
      # llama-swap in service-modules/local-ai.nix).
      #
      # `display-manager.service` alone loses nothing: at boot the display
      # manager starts and pulls this in, and a session restart is exactly
      # when the card needs clearing. What goes away is the reclaim nobody
      # asked for, on a deploy that was not touching the session at all.
      wantedBy = ["display-manager.service"];
      before = ["display-manager.service"];

      # Ordered after the units it bounces, which matters only inside a
      # transaction that is already restarting them — i.e. a deploy.
      # Without it, activation queues both this unit's `try-restart` and
      # the system's own restart of the same unit, and systemd resolves
      # that by cancelling one. MEASURED on ernst 2026-10-10, first
      # activation after deploy:
      #
      #   systemctl[1823271]: Job for llama-swap.service canceled.
      #   clanarchy-gpu-preempt.service: Failed with result 'exit-code'.
      after = ["local-fs.target"] ++ cfg.gpu.preempt.units;

      serviceConfig = {
        Type = "oneshot";

        # NO RemainAfterExit, and here it is doing more work than in the
        # units above. It is what lets `systemctl start` re-run this: the
        # session wrapper calls it on EVERY entry, including the relogins
        # that follow a crash, and a unit left "active (exited)" would
        # silently do nothing from the second call onwards — which is
        # precisely the run that matters.
        RemainAfterExit = false;

        # Bounded, because this sits in front of the television starting.
        # A wedged inference server must not mean a TV that never lights up.
        TimeoutStartSec = "60s";

        # `try-restart` rather than `restart`, for two separate reasons:
        #
        #   * at boot this unit is ordered BEFORE the display manager and so
        #     runs before llama-swap has started. `restart` would start it
        #     there, racing its own unit ordering; `try-restart` is a no-op
        #     on an inactive unit, so boot is unaffected.
        #   * `stop` would be wrong too. llama-swap carries
        #     Restart=on-failure, which does not cover a clean stop, so a
        #     stopped swapper stays stopped and every consumer of the model
        #     loses it until someone notices. A restart frees the VRAM — the
        #     backends are children of that cgroup — and leaves the swapper
        #     up and able to reload on the next request.
        # THIS UNIT MUST NOT FAIL, and the `-` prefix is how that is said.
        # It sits in front of the television starting, and a failure here
        # is not a reason to keep the TV dark — the session wrapper calls
        # it and carries on regardless, the reserve means a reclaim is an
        # optimisation rather than a precondition, and the breaker is
        # behind both. What a hard failure WOULD buy is a permanently
        # degraded `systemctl --failed` and an ntfy alert every deploy.
        #
        # The ordering above removes the known cause; this removes the
        # consequence of any cause not yet known.
        ExecStart =
          map
          (u: "-${pkgs.systemd}/bin/systemctl try-restart ${u}")
          cfg.gpu.preempt.units;
      };
    };

    # Plasma's own "Kodi" entry would start a second, windowed client — see
    # menuEntry.enable in modules/desktop/kodi.nix.
    clanarchy.desktop.kodi.menuEntry.enable = false;

    # Host-side listener for session-change requests — from Kodi's favourites
    # and Steam's "Media Mode" entry (see requestFile).
    #
    # A path unit rather than a socket: the payload is one short word, the
    # writers are unprivileged launchers, and a file in a directory they
    # already own needs no new plumbing.
    systemd.paths.clanarchy-session-request = {
      description = "Watch for session-change requests";
      wantedBy = ["multi-user.target"];
      pathConfig = {
        PathChanged = requestFile;
        # The request file lives in a directory the couch user owns, so it may
        # legitimately not exist yet at boot.
        MakeDirectory = false;
      };
    };

    systemd.services.clanarchy-session-request = {
      description = "Apply a session-change request";
      path = [pkgs.coreutils];
      serviceConfig.Type = "oneshot";
      # Runs as root, so no polkit hop — but it only ever passes the request
      # through the same switcher the couch user could have called directly,
      # which rejects anything outside the known session names.
      script = ''
        req="$(cat ${requestFile} 2>/dev/null || true)"
        : > ${requestFile} || true

        [ -n "$req" ] || exit 0
        exec ${sessionSelect}/bin/clanarchy-session-select "$req"
      '';
    };

    # Let the couch user manage *only* the display manager (and the GPU
    # preempt unit). Narrower than adding them to wheel or handing out a
    # blanket systemd sudo rule.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        var allowed = ${builtins.toJSON manageableUnits};
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            allowed.indexOf(action.lookup("unit")) !== -1 &&
            subject.user == "${cfg.user}") {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
