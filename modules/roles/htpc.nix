# HTPC role — couch machine: boots into Steam Big Picture or Kodi, switches
# to a niri + Noctalia desktop and back.  The Steam Deck experience on
# ordinary hardware.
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
# cannot be flipped at runtime.  Instead the display manager is pointed at a
# single wrapper session, `clanarchy-htpc`, whose Exec reads a state file and
# execs the gamescope Steam session, Kodi or the niri desktop.  Switching is then
# "write the file, restart the display manager" — the same shape as SteamOS.
#
#   /var/lib/clanarchy-session/current
#     "gamescope" | "desktop" | "kodi" | "bigscreen"
#
# ("plasma" is still accepted everywhere a mode is read, as an alias of
# "desktop": it is what Steam passes, and what a state file written before
# 2026-11-04 holds.)
#
# ── Ways to switch, without a terminal ─────────────────────────────────────
#
#   from Big Picture   power menu → "Switch to Desktop"     → desktop
#                      Library → "Media Mode"               → kodi
#   from Kodi          power menu → Exit                    → Big Picture
#                      Favourites → "Gaming Mode"           → Big Picture
#                      Favourites → "Desktop"               → desktop
#   from the desktop   launcher → "Return to Gaming Mode"   → Big Picture
#                      launcher → "Return to Media Mode"    → kodi
#
# Plus `clanarchy-session-select <mode>` over SSH.
#
# The directory is owned by the couch user so the switch needs no root, and a
# polkit rule lets that user restart display-manager.service (and nothing
# else).
#
# ── The third mode: bigscreen ─────────────────────────────────────────────
# "bigscreen" is not a display-manager session.  It lives in an nspawn
# container that owns the TV GPU outright — a design from when Bigscreen
# needed a newer Plasma than this machine's channel had; that reason is gone
# (see the SUPERSEDED note in modules/desktop/bigscreen.nix), and the mode is
# parked.  Selecting it therefore means "stop the display manager, start
# the container" rather than "exec a different session binary", and the two
# arms are mutually exclusive because both want KMS on the same card.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.roles.htpc;

  stateDir = "/var/lib/clanarchy-session";
  stateFile = "${stateDir}/current";

  # Presence of this file means "bigscreen is the active mode".
  #
  # It exists so the display manager can be kept from starting *at all* in
  # that mode, via ConditionPathExists below.  The alternative — letting the
  # DM start and having the boot dispatcher stop it again — races with
  # autologin and shows a desktop session flashing up on the TV before it is
  # torn down.  A condition is evaluated at unit start, so the DM is simply
  # skipped instead.
  flagFile = "${stateDir}/bigscreen-active";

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
    ++ lib.optional cfg.mediaClient.enable "kodi.bin"
    # The desktop arm. niri-session runs `niri --session` under UWSM, as a
    # systemd USER unit (wayland-wm@niri\x2dsession) — outside the session
    # scope a display-manager restart tears down, which is exactly the
    # orphan case above. Killing it by name is what releases the card.
    ++ ["niri --session"];

  # Drop-box for "please switch to <mode>", read by a root service on the host.
  #
  # Two writers. The Bigscreen container: it has no route to host systemd,
  # and giving it one would hand it far more than "switch my session", so the
  # only thing that crosses is a short string in a file on the already-shared
  # state directory. And Steam's "Media Mode" library entry: a program
  # launched INSIDE gamescope cannot run the switcher itself, because the
  # switcher's first act is to kill gamescope — and with it Steam and the
  # entry's own process — before it reaches the display-manager restart.
  # Writing the word and exiting leaves the switch to something outside the
  # session. The host validates it against the names the switcher accepts.
  requestFile = "${stateDir}/request";

  # The nspawn unit backing the "bigscreen" mode. Named here so the switcher,
  # the boot dispatcher and the polkit rule cannot drift apart.
  bigscreenUnit = "container@${config.clanarchy.desktop.bigscreen.containerName}.service";

  # The exact set of units the couch user may start/stop. Kept as a list so
  # the polkit rule below is a membership test rather than a growing chain of
  # string comparisons.
  manageableUnits =
    [
      "display-manager.service"
    ]
    ++ lib.optional (cfg.gpu.preempt.units != []) "clanarchy-gpu-preempt.service"
    ++ lib.optional cfg.bigscreen.enable bigscreenUnit;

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
  # in under a second, SDDM falls back to the greeter, and the TV shows a login
  # form forever after — the couch user never gets Big Picture at all.
  #
  # Waiting holds the VT instead, and Big Picture starts the moment the TV
  # wakes.  It applies to every arm: the desktop's niri has no more to do with a
  # card that has no output than gamescope does.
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
  # produces, so mediaClient.audioProfile cannot match on tvAudioNodeMatch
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
  # compositor that aborts does not take SDDM down with it, so the unit never
  # restarts and its limits never apply. MEASURED on ernst 2026-10-09 —
  # gamescope dumped core nine times between 20:27:46 and 20:38:15 while
  # display-manager.service stayed `active (running)` throughout. SDDM's
  # own `Relogin=true` was restarting the SESSION, and this wrapper is the
  # only thing in the loop that sees that happen.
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
              # END OF THE CHAIN. Do NOT exit — exiting is what the display manager
              # answers with another relogin, which is the loop this exists to
              # break. Holding the session process open is what stops it, and it
              # leaves a message on the screen instead of a black flicker.
              printf 'clanarchy-session: %s also looped (%s starts). Every fallback is exhausted.\n' \
                "$mode" "$starts" >&2
              printf 'Nothing further to try automatically. Over SSH:\n' >&2
              # The session's stderr goes to SDDM's per-session log, NOT the
              # journal — MEASURED on ernst 2026-10-12, where a demotion printed
              # here was absent from `journalctl -t clanarchy-session` and present
              # in the file below. Advice on a screen nobody can scroll has to be
              # the command that actually works.
              printf '  tail ~go/.local/share/sddm/wayland-session.log\n' >&2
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
    rm -f ${switchMarker}
    ${crashBreaker}
    ${waitForDisplay}
    ${gpuPreempt}
    case "$mode" in
      ${
      # "bigscreen" lands on the desktop only while that arm is actually built.
      # If the display manager is running at all then bigscreen is not the
      # active mode — the boot dispatcher stops the DM before starting the
      # container — so reaching this point with mode=bigscreen means
      # something got out of step, and the desktop is usable rather than a
      # black screen.
      #
      # With the arm not built, a recorded "bigscreen" is stale state from
      # when it was (the value survives in /persist), and honouring it would
      # land the couch user in a mouse-and-keyboard desktop on a machine
      # configured to boot into Big Picture.  Let it fall through to the
      # default instead.
      if cfg.bigscreen.enable
      then "desktop|plasma|bigscreen)"
      else "desktop|plasma)"
    }
        # niri + Noctalia under UWSM — the exact Exec of niri-uwsm.desktop,
        # the session jens and miralda log into.
        exec ${pkgs.uwsm}/bin/uwsm start -F -- /run/current-system/sw/bin/niri-session ;;
      ${lib.optionalString cfg.mediaClient.enable ''
      kodi|media)
        # NOT exec: we need to run something after Kodi exits.
        #
        # Kodi's power menu offers "Exit", and the display manager is set to
        # relogin, so the wrapper would be re-entered, read "kodi" from the
        # state file again and restart Kodi — an inescapable loop on a
        # machine whose only input device may be a game controller. Dropping
        # back to the gaming session on exit mirrors what SteamOS does with
        # its own mode switch, and leaves the couch user somewhere they can
        # navigate rather than staring at the same screen they just tried to
        # leave.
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
        if ${cfg.mediaClient.exe} ${cfg.mediaClient.arguments}; then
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
        exit 0
        ;;
    ''}
      *)      exec /run/current-system/sw/bin/steam-gamescope ;;
    esac
  '';

  # One wrapper session for the display manager to target.
  sessionFile =
    (pkgs.writeTextDir "share/wayland-sessions/clanarchy-htpc.desktop" ''
      [Desktop Entry]
      Name=Clanarchy HTPC
      Comment=Steam Big Picture, Kodi or the niri desktop, selected at runtime
      Exec=${sessionRun}
      Type=Application
    '').overrideAttrs
    (_: {passthru.providedSessions = ["clanarchy-htpc"];});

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
        desktop|niri|plasma|plasma-wayland|plasma-x11) mode=desktop ;;
        ${lib.optionalString cfg.mediaClient.enable ''
        kodi|media|tv)                             mode=kodi ;;
      ''}
        ${
        # Only accept "bigscreen" when the container was actually built —
        # otherwise the switcher would happily record a mode whose unit
        # does not exist and leave the machine with no session at all.
        lib.optionalString cfg.bigscreen.enable ''
          bigscreen|tv|mediacenter)                   mode=bigscreen ;;
        ''
      }
        *)
          echo "usage: clanarchy-session-select {gamescope|desktop${
        lib.optionalString cfg.mediaClient.enable "|kodi"
      }${lib.optionalString cfg.bigscreen.enable "|bigscreen"}}" >&2
          exit 2
          ;;
      esac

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

      # The display manager and the Bigscreen container both want KMS on the
      # TV's GPU, so exactly one of them may run.  Whichever we are leaving
      # is stopped first and allowed to release the card before the other is
      # started — hence stop/start rather than a single restart on this path.
      #
      # The flag file is what keeps the two apart across reboots: while it
      # exists the display manager's start condition fails, so nothing else
      # has to remember to hold it back.
      if [ "$mode" = bigscreen ]; then
        touch ${flagFile}
        systemctl stop display-manager.service || true
        exec systemctl start ${bigscreenUnit}
      fi

      ${lib.optionalString cfg.bigscreen.enable ''
        rm -f ${flagFile}
        systemctl stop ${bigscreenUnit} || true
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
    "Desktop" = {
      bin = pkgs.writeShellScriptBin "clanarchy-switch-to-desktop" ''
        exec ${lib.getExe sessionRequest} desktop
      '';
      thumb = "${pkgs.nixos-icons}/share/icons/hicolor/256x256/apps/nix-snowflake.png";
    };
    "Gaming Mode" = {
      bin = pkgs.writeShellScriptBin "clanarchy-switch-to-gaming" ''
        exec ${lib.getExe sessionRequest} gamescope
      '';
      thumb = "${pkgs.steam-unwrapped}/share/icons/hicolor/256x256/apps/steam.png";
    };
  };

  # Steam's Big Picture "Switch to Desktop" button shells out to
  # `steamos-session-select`.  Provide it under that name so the in-UI
  # button works instead of only our own launcher.
  steamosShim = pkgs.writeShellApplication {
    name = "steamos-session-select";
    runtimeInputs = [sessionSelect];
    text = ''
      # Steam passes "plasma" / "plasma-wayland" / "desktop" here; anything
      # we don't recognise falls through to the usage error.
      mode="''${1:-desktop}"
      ${lib.optionalString cfg.bigscreen.enable ''
        # With the Bigscreen arm built, "leave Gaming Mode" should land on the
        # TV shell rather than a mouse-and-keyboard desktop — on a couch
        # machine the thing you want on the other side of Steam's "Switch to
        # Desktop" is Bigscreen.  The niri desktop is still reachable
        # deliberately, via `clanarchy-session-select desktop`.
        case "$mode" in
          plasma|plasma-wayland|plasma-x11|desktop) mode=bigscreen ;;
        esac
      ''}
      exec clanarchy-session-select "$mode"
    '';
  };

  # Artwork for the media client's Steam entry.
  #
  # Both are rasterised from the app's own scalable icon: Steam's image
  # loader handles PNG/JPG/TGA but not SVG, so pointing the shortcut at
  # `hicolor/scalable` directly yields an entry with no icon at all.
  #
  # The 600×900 tile is the one that matters — it is what Big Picture shows
  # in the library grid, and Steam's fallback for a shortcut without one is a
  # grey rectangle with the name printed on it.
  #
  # The background is deliberately dark rather than the app's own brand
  # colours: Jellyfin's mark *is* a purple-to-blue gradient, so putting it on
  # that same gradient renders the logo all but invisible (tried, looked like
  # a broken image). Dark backing makes it pop, and Steam does not draw the
  # name over portrait art, so the label is baked in.
  mediaArtwork = let
    src = cfg.mediaClient.artwork;
    label = lib.escapeShellArg cfg.mediaClient.name;
  in {
    icon = pkgs.runCommand "media-client-icon.png" {
      nativeBuildInputs = [pkgs.librsvg];
    } "rsvg-convert -w 256 -h 256 ${src} -o $out";

    cover =
      pkgs.runCommand "media-client-cover.png" {
        nativeBuildInputs = [pkgs.librsvg pkgs.imagemagick];
      } ''
        rsvg-convert -w 380 -h 380 ${src} -o logo.png
        magick -size 600x900 gradient:'#241a33-#0c0c12' \
          logo.png -gravity center -geometry +0-70 -composite \
          -font ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSans-Bold.ttf \
          -pointsize 64 -fill '#f2f2f7' -gravity center -annotate +0+220 ${label} \
          png:$out
      '';
  };

  # `withPackages` SILENTLY DROPS ADD-ONS BUILT AGAINST A DIFFERENT KODI.
  # Its filter is `drv ? kodiAddonFor && drv.kodiAddonFor == kodi`, so an
  # add-on taken from `pkgs.kodiPackages` (which targets plain `kodi`) while
  # wrapping `kodi-gbm` is discarded with no error and no warning — it
  # produces an environment byte-identical to one with no add-on at all.
  # Anything added to mediaClient.addons must come from the selector's own
  # argument `p`, never from `pkgs.kodiPackages`.  Keep that in mind before
  # "just adding" a skin or PVR client here.

  # Kodi 21.3 with upstream xbmc/xbmc#27320 backported (merged to master
  # 2025-10-17, never to Omega; vendored as fetched with `gh pr diff --patch`,
  # applies to 21.3 unmodified).
  #
  # Every add-on invocation runs in a sub-interpreter that
  # CPythonInvoker::onExecutionDone tears down after swapping to the main
  # thread state. 21.3 finds that state with
  # PyInterpreterState_ThreadHead(PyInterpreterState_Main()), without the
  # GIL and from a thread that does not own it, and then PyThreadState_Swap
  # segfaults. #27320 keeps the main thread state from Py_Initialize and
  # creates a per-thread state instead of borrowing one across threads.
  # MEASURED on ernst: 14 kodi.bin SIGSEGVs between 2026-11-04 and
  # 2026-11-24, six of them 19:50–01:18 on 11-23/24; all 10 whose core was
  # still on disk crashed in PyThreadState_Swap or PyEval_RestoreThread
  # under CPythonInvoker.
  #
  # NOT a Python downgrade: Kodi 21 against python311Packages was tried and
  # does not build in this nixpkgs (numpy 2.5 needs >= 3.12, Pillow needs
  # numpy). Drop the patch when nixpkgs moves to Kodi 22.
  kodiBase = pkgs.kodi-gbm.overrideAttrs (old: {
    patches = (old.patches or []) ++ [./pkgs/kodi-pr27320-python-threadstate.patch];
  });

  # The client as Big Picture launches it: scaled for the couch.
  #
  # A wrapper rather than launch options on the Steam entry, because Steam
  # stores those in the same binary blob as everything else and a
  # `VAR=x %command%` prefix is Steam-version-dependent shell handling we
  # would rather not depend on. A wrapper is just a program, and it works
  # identically if someone runs it from a terminal to debug.
  #
  # Referenced through /run/current-system/sw/bin for the same reason
  # mediaClient.exe is: the Steam app id is derived from the exe string, so a
  # store path that moves each rebuild would orphan the library entry.
  mediaClientTvLauncher = pkgs.writeShellApplication {
    name = "clanarchy-media-client-tv";
    text = ''
      export QT_SCALE_FACTOR=${cfg.mediaClient.scaleFactor}
      exec ${cfg.mediaClient.exe} "$@"
    '';
  };

  # Whatever the Steam entry should actually run — the wrapper when a scale
  # factor is configured, the client itself when it is not.
  mediaClientShortcutExe =
    if cfg.mediaClient.scaleFactor == null
    then cfg.mediaClient.exe
    else "/run/current-system/sw/bin/clanarchy-media-client-tv";

  # Desktop-mode launcher for the trip back, so returning to Gaming Mode
  # doesn't require a terminal.
  returnLauncher = pkgs.makeDesktopItem {
    name = "clanarchy-return-to-gaming";
    desktopName = "Return to Gaming Mode";
    comment = "Restart into the Steam Big Picture session";
    icon = "steam";
    exec = "${sessionSelect}/bin/clanarchy-session-select gamescope";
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
    comment = "Restart into the ${cfg.mediaClient.name} session";
    icon = "kodi";
    exec = "${sessionSelect}/bin/clanarchy-session-select kodi";
    categories = ["AudioVideo"];
  };

  # Kodi settings this role owns. See mediaClient.guiSettings for what each
  # one is and why it is not left to the UI; the short version is that all
  # three are silent when wrong and persisted, so a fresh install starts
  # broken and stays broken.
  #
  # Values are the on-disk strings, because that is what guisettings.xml
  # holds.
  baselineGuiSettings = {
    "general.addonupdates" = "2";
    "videoplayer.useprimedecoder" = "false";
    "videoplayer.adjustrefreshrate" = "0";
  };

  # The user's entries win per-id, and may add ids the baseline says nothing
  # about. `//` rather than a merged option default on purpose: a default
  # attrset is REPLACED wholesale by any definition, so declaring one setting
  # would silently drop the other three.
  effectiveGuiSettings = baselineGuiSettings // cfg.mediaClient.guiSettings;
in {
  # The desktop arm is the fleet's niri + Noctalia desktop. NOT through the
  # inventory `desktop` service: that would make ernst a "niri machine" in
  # every sense the service implies, and this role only wants the session.
  # Stylix, which the shared niri/Noctalia Home Manager modules need, is added
  # in flake.nix (clan.machines.ernst) — `inputs` cannot be used in `imports`.
  imports = [
    ../desktop/niri.nix
    ../desktop/bigscreen.nix
    ../gaming-common.nix
  ];

  options.clanarchy.roles.htpc = {
    enable = lib.mkEnableOption "HTPC role (Steam Big Picture, Kodi and a niri desktop, with runtime session switching)";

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
      type = lib.types.enum ["gamescope" "desktop" "kodi" "bigscreen"];
      default = "gamescope";
      description = ''
        Which session to land in when no choice has been made yet — i.e.
        first boot, and after `/persist` is reset. Deck-like behaviour is
        `gamescope`; `kodi` for a machine that is mostly for watching things;
        `desktop` (niri + Noctalia) if it should feel like a desktop that
        happens to game.

        `kodi` requires `mediaClient.enable`, `bigscreen` requires
        `bigscreen.enable`.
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
        cannot: a compositor that dies does not take SDDM with it, so
        display-manager.service never restarts and its limits never apply.
        What happens instead is SDDM's `Relogin=true` starting the SESSION
        again, which only the session wrapper can see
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

    bigscreen = {
      enable = lib.mkEnableOption ''
        the Plasma Bigscreen mode, run from an nspawn container.

        Off by default: it takes exclusive KMS ownership of the TV's GPU
        while active, and it is parked — it showed a black screen (clan.nix,
        docs/guides/htpc-bigscreen.md)
      '';

      gpu.pciAddress = lib.mkOption {
        type = lib.types.str;
        description = ''
          PCI address of the GPU driving the TV — passed straight through to
          `clanarchy.desktop.bigscreen.gpu.pciAddress`, which documents how
          to find it.
        '';
        example = "0000:03:00.0";
      };

      uid = lib.mkOption {
        type = lib.types.int;
        description = ''
          Numeric uid of the couch user. Must match the host's, since nspawn
          does not remap ids across the bind-mounted home.
        '';
        example = 1001;
      };

      gid = lib.mkOption {
        type = lib.types.int;
        default = 100;
        description = "Numeric primary gid of the couch user. Same matching requirement as `uid`.";
      };

      extraPackages = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [];
        description = ''
          Applications to install inside the container, from the host's
          `pkgs` (one nixpkgs for both) — see the corresponding option in
          modules/desktop/bigscreen.nix.
        '';
        example = lib.literalExpression "[ pkgs.jellyfin-media-player ]";
      };
    };

    mediaClient = {
      enable =
        lib.mkEnableOption "a couch media client alongside the gaming session"
        // {default = true;};

      addons = lib.mkOption {
        type = lib.types.functionTo (lib.types.listOf lib.types.package);
        default = p:
          with p; [
            # The server integration itself: syncs the Jellyfin library into
            # Kodi's own database, so browsing is local and instant.
            jellyfin

            # Not optional in practice. Whenever the server does *not* hand
            # over the original file — a transcode, a remux, anything the
            # client cannot direct-play — Jellyfin delivers HLS, and Kodi
            # cannot play HLS without this. Leaving it out produces a setup
            # that works perfectly until the first file that needs help and
            # then fails with nothing useful on screen.
            inputstream-adaptive

            # What add-ons actually call to check inputstream is present and
            # enabled before they hand it a stream. Jellyfin for Kodi uses it.
            inputstreamhelper

            # Auto-plays the next episode with the countdown card. The
            # Jellyfin add-on has explicit support for it, and it is most of
            # what makes a series feel like a TV app rather than a file
            # browser.
            upnext

            # Subtitle search from inside playback, for the cases where the
            # server has no embedded track worth using.
            a4ksubtitles

            # Remap the remote or controller from inside Kodi. Worth having
            # on a machine whose input devices are still an open question —
            # there is no keyboard in the living room by design.
            keymap

            # YouTube. Plays through inputstream-adaptive, which is already
            # above for Jellyfin's HLS — the same dependency, so this adds no
            # new plumbing.
            #
            # NEEDS RUNTIME SETUP AND WILL NOT WORK WITHOUT IT. The add-on
            # ships no usable API credentials: quota is per-key, Google
            # revokes the shared ones, so it needs a personal API key
            # (Settings -> API) and a sign-in for anything account-specific.
            # That is runtime state this file cannot set, and until it is
            # done the add-on installs cleanly and then fails at play time.
            #
            # PATCHED, NOT TAKEN AS-IS, and the patch is load-bearing rather
            # than cosmetic: the stock add-on plays about 70 seconds of any
            # video and then stops, because YouTube now demands a GVS
            # proof-of-origin token for the ANDROID_VR client it reaches for
            # and it has none. No released version fixes this — do not try a
            # version bump as the cure. See pkgs/youtube-kodi.nix for the log
            # signature, the upstream issues, and what dropping that client
            # costs (watch history).
            #
            # `p.callPackage` for the same reason the Immich add-on below
            # uses it: the override has to be built against the same kodi
            # this list is being wrapped for, or `withPackages` discards it
            # without a word.
            (p.callPackage ./pkgs/youtube-kodi.nix {})

            # The Tvheadend HTSP client — live TV and the DVR, against the
            # Tvheadend ernst already runs.
            #
            # THIS WAS DELIBERATELY EXCLUDED UNTIL NOW, and the reason it was
            # excluded has not gone away: an enabled-but-unconfigured PVR
            # add-on nags on every start. It is here because live TV is now
            # wanted, which was the stated condition for adding it — so the
            # nag is a task, not a surprise. Clear it in Settings -> Add-ons
            # -> PVR clients: host 10.0.90.18, port 9982, and LEAVE THE
            # USERNAME AND PASSWORD BLANK — this Tvheadend has no access
            # entries at all, so there is no credential to give it and
            # supplying one is more likely to fail than to help (measured
            # 2026-09-10; see containers/tvheadend.nix). Runtime state this
            # file cannot set either way.
            #
            # THE PATH TO THE SERVER TOOK TWO FIREWALLS, both now open and
            # neither expressible from here alone. HTSP was firewalled to
            # nobody; containers/tvheadend.nix admits the ernst host
            # (10.0.50.10) to 9982, and the UDM-Pro needed its own inter-VLAN
            # policy on top — VLAN 50 to VLAN 90 was `Block All` by default
            # and silently dropped the flow until `Allow Kodi to Tvheadend
            # HTSP` was added (2026-09-10, roadmap ledger L12). If live TV
            # ever goes dark, check BOTH, and check the router first: its
            # failure mode is a silent drop with no RST.
            pvr-hts

            # THE JOYSTICK DRIVER.  Without this a controller does nothing in
            # Kodi, and the way that presents is "the pad works in Steam but
            # not in Kodi" — which sounds like a pairing problem and is not.
            #
            # Kodi ships `kodi.binary.instance.peripheral`, and it is easy to
            # read that as joystick support already being present. It is not:
            # that is the API DECLARATION — the interface an add-on plugs
            # into — and `game.controller.*` are BUTTON-LAYOUT PROFILES. The
            # actual driver that opens /dev/input and turns events into Kodi
            # input is `peripheral.joystick`, which is this attribute, and
            # nothing was pulling it in.
            #
            # Found 2026-09-11 by pairing an Xbox pad: xpadneo bound it
            # correctly on the host (`gamepad detected`, js0/js1 present, the
            # rumble handshake ran) and Steam drove it fine, while Kodi had no
            # driver to see it with.
            #
            # From `p` like everything else here — see the withPackages trap at
            # the top of this file.
            joystick

            # MediathekView — catch-up TV for the German-language public
            # broadcasters, which is the same ARD/ZDF/3sat/arte material
            # `pvr-hts` above receives live. Live TV and the Mediatheken are
            # the two halves of the same content, so they belong together.
            #
            # UNUSUALLY FOR THIS LIST, IT NEEDS NO RUNTIME SETUP. `youtube`,
            # `pvr-hts` and the Immich add-on all do; this one does not. The
            # Mediatheken are open, so there is no key, no account and no
            # server address to hand it.
            #
            # WHAT IT DOES NEED IS DISK, and that is worth knowing before the
            # first launch looks like a hang. It keeps its own copy of the
            # MediathekView film list — `dbtype` defaults to `0`, the internal
            # SQLite store — and the initial import takes a while and is not
            # small. That lands in ~/.kodi/userdata/addon_data, which is
            # inside `persistenceDirectories`, so it is imported once rather
            # than on every boot. On a machine that rolls back its root this
            # is the difference between a working add-on and one that re-syncs
            # a database every time the TV is switched on.
            #
            # `dbtype` can also point at an external MySQL/MariaDB — that is
            # what the myconnpy dependency is for. Not worth it here: one
            # client, one living room, and it would add a database service to
            # ernst for no gain.
            #
            # PATCHED to drop the "Results Limited / Only the first 1000
            # results are shown." notification, which upstream fires on
            # ordinary browsing and offers no way to switch off. See
            # pkgs/mediathekview-kodi.nix for why the row cap is left where
            # it is rather than raised.
            #
            # From `p` like everything else here — see the withPackages trap
            # at the top of this file.
            (p.callPackage ./pkgs/mediathekview-kodi.nix {})

            # Immich (M22) — the household photo library on the TV.
            #
            # BUILT FROM THE SELECTOR'S OWN `p`, WHICH IS THE ENTIRE POINT OF
            # WRITING IT THIS WAY.  nixpkgs has no Immich add-on, so this is an
            # out-of-tree derivation (modules/roles/pkgs/immich-kodi.nix) — and
            # `p.callPackage` is what makes it a `kodi-gbm` add-on.  Taking it
            # from `pkgs.kodiPackages` instead would build it against plain
            # `kodi`, and `withPackages` would then DISCARD IT SILENTLY: its
            # filter is `drv.kodiAddonFor == kodi`, so the result would be an
            # environment byte-identical to one with no add-on at all.  That
            # warning is at the top of this file for a reason; this is the
            # first add-on here that can actually trip it.
            #
            # UNOFFICIAL THIRD-PARTY CODE, pinned to a tag.  Immich endorses no
            # Kodi client and this one's API compatibility is nobody's
            # contract — see the package file for what that costs and why it is
            # contained (a break here loses the TV browser and nothing else).
            #
            # NEEDS RUNTIME SETUP AND WILL NOT WORK WITHOUT IT, like `youtube`
            # and `pvr-hts` above: a server URL in the add-on's own settings,
            # and on ernst NO API key there. The URL is
            # `http://127.0.0.1:2283`, a loopback proxy that adds the key and
            # goes THROUGH TRAEFIK — never the container's VLAN-90 address.
            # A key in the add-on's settings ends up in kodi.log and the
            # texture DB; see machines/ernst/immich-kodi-proxy.nix.
            (p.callPackage ./pkgs/immich-kodi.nix {})

            # Navidrome — the household music library on the TV, closing the
            # last gap in this list: video, photos and live TV were all here
            # and music was not.
            #
            # `p.callPackage` FOR THE SAME REASON AS THE TWO ABOVE. nixpkgs
            # has no Navidrome add-on and no Subsonic client of any name, so
            # this is out-of-tree (pkgs/navidrome-kodi.nix), and taking it
            # from `pkgs.kodiPackages` would build it against plain `kodi` and
            # have `withPackages` drop it silently — see the trap at the top
            # of this file.
            #
            # THE SERVER NEEDS NO NEW PLUMBING, unlike `pvr-hts`. Navidrome is
            # already in the `arr` container on this very machine and already
            # fronted by Traefik at navidrome.goclan.org, in `appApiHosts` and
            # `wanExposed` — so there is no firewall to open and no VLAN
            # policy to add. docs/guides/navidrome-clients.md lists the
            # clients; this is the third.
            #
            # NEEDS RUNTIME SETUP AND WILL NOT WORK WITHOUT IT: server URL,
            # username and password in the add-on's own settings. The URL
            # default is `http://localhost:4533` and is wrong here. The
            # password must be the PASSWORD — Subsonic derives a fresh salted
            # token per request, so there is no token to substitute.
            #
            # WHILE YOU ARE IN THERE, TURN THE OFFLINE CACHE OFF. It defaults
            # on at 2000 MB and would copy ernst's music onto ernst, into
            # ~/.kodi/userdata/addon_data — which `persistenceDirectories`
            # keeps, on the mirrored system pool. See the package file.
            #
            # It registers an `xbmc.service` as well as a plugin; that is the
            # scrobbler, and it is expected.
            (p.callPackage ./pkgs/navidrome-kodi.nix {})

            # NO SKIN IS SHIPPED, and that is a change from how this role
            # started. `osmc-skin` was here — the only skin nixpkgs packages —
            # and it was REMOVED on 2026-09-07 because it breaks Kodi on
            # ernst: once selected, the UI it draws cannot be used to select
            # anything else, so the setting is unreachable from inside the
            # program that owns it.
            #
            # That is a nastier failure than "a skin looks wrong". Kodi keeps
            # the active skin in ~/.kodi as runtime state, so the bad choice
            # survives every rebuild, and the only escape is editing
            # guisettings.xml or deleting the profile. Shipping a skin that
            # can trap the session is not worth the one skin nixpkgs has.
            #
            # Kodi's built-in `skin.estuary` needs no package and cannot be
            # uninstalled, so removing this leaves a working UI rather than
            # none — see the dangling-skin repair unit below, which is what
            # actually gets a trapped session back.
            #
            # EVERY OTHER SKIN — Arctic Reborn, Arctic Horizon, Arctic Zephyr,
            # Aeon Nox — exists solely in Kodi's own or a third-party
            # repository. They install at runtime and persist in ~/.kodi, and
            # they CANNOT be declared here. Install one from Settings ->
            # Add-ons once the UI is reachable; the repair unit leaves it
            # alone, because by then the directory exists.
          ];
        defaultText = lib.literalExpression ''
          p: with p; [
            jellyfin inputstream-adaptive inputstreamhelper upnext a4ksubtitles
            keymap pvr-hts joystick
            (p.callPackage ./pkgs/youtube-kodi.nix { })
            (p.callPackage ./pkgs/mediathekview-kodi.nix { })
            (p.callPackage ./pkgs/immich-kodi.nix { })
            (p.callPackage ./pkgs/navidrome-kodi.nix { })
          ]
        '';
        description = ''
          Add-ons built into the client package, as a `withPackages` selector.

          Declared here rather than installed from Kodi's repository at
          runtime so they survive a rebuild and are visible in the config
          rather than only in `~/.kodi`.

          Deliberately excluded, having been considered:

          - `jellycon` — a second, lighter Jellyfin add-on that browses the
            server live instead of syncing. Running both against one server
            is a good way to get two libraries that disagree.
          - `trakt` — Jellyfin already tracks watched state and syncs it
            back, so this mostly adds a second scrobbler racing the first.
          - `netflix` — needs Widevine and a login; DRM plumbing this role
            has no business carrying.

          `pvr-hts` USED TO BE ON THAT LIST — held back only until live TV
          was actually wanted, because an unconfigured PVR add-on nags on
          every start. That day came, so it is now in the set above; the nag
          is cleared by pointing it at Tvheadend, not by removing it.

          `youtube`, `pvr-hts` and the Immich add-on all need runtime
          configuration that this file cannot express (an API key, a server
          address, and both respectively). They are inert-but-installed until
          that is done — see the comments on each in the default above.

          The Immich one is additionally the only add-on here that is NOT from
          nixpkgs: it is an out-of-tree derivation built from this selector's
          own argument, which is what keeps it a `kodi-gbm` add-on rather than
          one `withPackages` discards without a word.
        '';
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = kodiBase.withPackages cfg.mediaClient.addons;
        defaultText = lib.literalExpression "pkgs.kodi-gbm (with xbmc/xbmc#27320 backported) .withPackages config.clanarchy.roles.htpc.mediaClient.addons";
        description = ''
          Media client to install. Kodi with the Jellyfin add-on, talking to
          the Jellyfin server ernst already runs in an nspawn container. The
          add-on set is `mediaClient.addons`.

          ── Why not Jellyfin Media Player ────────────────────────────────
          It was the obvious choice and it does not work here. JMP is a Qt
          shell that is supposed to play through mpv, advertising mpv's codec
          support to the server. The nixpkgs build ships no web client (975 KB
          total, no JS at all), so it loads jellyfin-web from the server — and
          the mpv player plugin never registers into that page. Measured on
          ernst 2026-09-04: the client's own log shows jellyfin-web loading
          `htmlVideoPlayer` and no JMP player, and the playback URL carries

            VideoCodec=av1,h264,vp9   AudioCodec=aac,opus,flac
            TranscodeReasons=ContainerNotSupported,VideoCodecNotSupported,
                             AudioCodecNotSupported

          i.e. QtWebEngine's HTML5 <video> capabilities, not mpv's. So every
          HEVC file is transcoded to H.264 and every Dolby track flattened to
          stereo AAC, no matter what JMP's own audio and video settings say —
          those settings feed the mpv path, which is not the one running. On
          this hardware that meant a 4K Dolby Vision tone-map on the iGPU at
          0.87x realtime: a film that could not finish.

          Kodi decodes in-process. It direct-plays HEVC and Dolby Vision and
          bitstreams AC3/E-AC3/TrueHD to the receiver, so the server does no
          work at all.

          ── Why not Plasma Bigscreen ─────────────────────────────────────
          Not packaged in 26.05 — the top-level attribute is a throwing alias
          pointing at `kdePackages.plasma-bigscreen`, which does not exist.

          `kodi-wayland` rather than plain `kodi`: the session it launches
          into is gamescope, which is a Wayland compositor.
        '';
      };

      name = lib.mkOption {
        type = lib.types.str;
        default = "Kodi";
        description = "Name the client appears under in the Steam library.";
      };

      # ── Client settings that are NOT declarable, and were hard to find ───
      #
      # Kodi rewrites ~/.kodi/userdata/guisettings.xml on exit, so nothing
      # here can own these. They are runtime state, persisted with the rest of
      # ~/.kodi. Recorded because all three cost an evening to find and a
      # fresh install starts from the wrong value on every one.
      #
      # videoplayer.useprimedecoder = false
      #   Must be off. Kodi's DRMPRIME decoder returns no buffer at all for
      #   10-bit content on this GPU:
      #     CDVDVideoCodecDRMPRIME::GetPicture - videoBuffer:nullptr
      #                                          format:yuv420p10le
      #   The symptom is vicious: audio plays, the receiver lights up, and
      #   the screen shows only the Kodi UI — it looks like a rendering or
      #   compositor problem, not a decoder one. With it off Kodi uses
      #   FFmpeg/VAAPI on the same card, decodes 4K HEVC at ~8% CPU, and
      #   the nullptr errors go to zero.
      #
      # videoplayer.adjustrefreshrate = 0
      #   Has to stay off, which is the sad one. It *works* — the log shows
      #   "Display resolution ADJUST : 3840x2160 @ 24.000000 Hz" — and then
      #   the modeset tears down the EGL surface and Kodi aborts:
      #     VideoPlayer: OnLostDisplay received
      #     eglSwapBuffers failed (EGL_BAD_ALLOC)
      #   Four SIGABRTs in six minutes, one per play. A 2 s
      #   videoscreen.delayrefreshchange did not help. amdgpu/EGL, not
      #   config. Revisit on a kernel or Kodi bump; until then 24p judders.
      #
      # The audio settings that were here are now DECLARED, not described —
      # machines/ernst/htpc.nix sets them via mediaClient.guiSettings, because
      # they are facts about one living room's HDMI chain rather than about
      # the role. What was written here was also, by 2026-09-14, wrong:
      #
      #   "the TV's ELD advertises LPCM 2ch only"      — no longer true
      #   "Kodi does not even offer truehdpassthrough" — it does now
      #
      # Both were accurate when ernst's dGPU drove the TV directly. An HDMI
      # audio extractor now sits in that path, feeding a soundbar on its own
      # branch, and it synthesises the EDID the GPU reads. The ELD went from
      # 4 SADs (LPCM 2ch, AC-3, E-AC3, TrueHD) to 7, gaining DTS, DTS-HD and
      # LPCM 8ch. The lesson worth keeping is not the numbers: it is that
      # EVERY AUDIO CAPABILITY STATEMENT HERE IS ABOUT THE CABLE CHAIN, and a
      # box added between GPU and TV invalidates all of them at once.
      persistenceDirectories = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [".kodi"];
        description = ''
          Home-relative directories the client keeps its state in, added to
          the couch user's impermanence set.

          Not optional in practice. Home is rolled back on every boot here,
          and Kodi keeps everything — the Jellyfin add-on, the server it is
          paired with, the login, the library cache, every setting — under
          `~/.kodi`. Without this the client comes up as a fresh install after
          each reboot and someone has to re-add the server from the sofa.
        '';
      };

      guiSettings = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        example = lib.literalExpression ''
          {
            "audiooutput.passthrough" = "true";
            "general.addonupdates" = "1";   # override a baseline entry
          }
        '';
        description = ''
          Kodi settings this role owns, as setting-id → value, written into
          `~/.kodi/userdata/guisettings.xml` before the session starts.

          THIS FILE USED TO SAY THESE COULD NOT BE DECLARED, and that was
          wrong rather than merely incomplete. The reasoning was "Kodi
          rewrites guisettings.xml on exit, so nothing here can own them" —
          true about the rewrite, false about the conclusion. Kodi READS the
          file at start and WRITES it at exit, so a unit ordered
          `before = display-manager.service`, while the session is down, owns
          every one of them. The settings below were carried as prose for
          exactly as long as that reasoning went unchallenged.

          Merged OVER a baseline this role sets (see `baselineGuiSettings`),
          so an entry here overrides the role's value for that id and any
          other id is added. The baseline is:

          - `general.addonupdates = 2` — never check for updates, so that
            `mediaClient.addons` is what actually runs. Without it Kodi
            prefers a newer copy in `~/.kodi/addons` over the one in the
            wrapped package and installs updates from repository.xbmc.org
            automatically, so a declared add-on silently stops being the
            running add-on: nothing errors, `nix` still builds what is
            declared, and `~/.kodi` is persisted so the shadow survives every
            rebuild. Found on ernst 2026-09-13, where `plugin.video.youtube`
            was declared at 7.4.3 and had been running a self-installed 7.4.4
            since 2026-09-10.

          - `videoplayer.useprimedecoder = false` — Kodi's DRMPRIME decoder
            returns no buffer at all for 10-bit content on this GPU
            (`GetPicture - videoBuffer:nullptr format:yuv420p10le`). The
            symptom is vicious: audio plays, the receiver lights up, and the
            screen shows only the Kodi UI, which looks like a rendering
            problem rather than a decoder one.

          - `videoplayer.adjustrefreshrate = 0` — has to stay off. It works,
            and then the modeset tears down the EGL surface and Kodi aborts
            (`OnLostDisplay`, `eglSwapBuffers failed (EGL_BAD_ALLOC)`): four
            SIGABRTs in six minutes, one per play. amdgpu/EGL, not config.
            Revisit on a kernel or Kodi bump.

          VALUES ARE THE ON-DISK STRINGS, not Nix types — `"true"`, `"2"`,
          `"false"` — because that is what the XML holds and a bool here
          would just have to be converted back. Enum settings are integers
          whose meaning is Kodi's; check an existing guisettings.xml rather
          than guessing.

          Set an id to the value Kodi already has and the unit does nothing;
          it only rewrites what disagrees.
        '';
      };

      pinGuiSettings = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether to enforce `guiSettings` at all.

          These are settings whose WRONG value is silent. Nothing errors,
          nothing warns, and `nix` still builds exactly what is declared — the
          machine just quietly behaves differently from its own config, and
          `~/.kodi` is in `persistenceDirectories`, so a wrong value outlives
          every rebuild rather than being corrected by one. Each entry in the
          baseline cost an evening to find, and a fresh install starts from
          the wrong value on all of them.

          WHAT ENFORCEMENT CANNOT DO, for the add-on case specifically: it
          stops NEW shadows, not one that already exists. A copy already
          sitting in `~/.kodi/addons` keeps winning on version whether or not
          updates are checked. Clearing one is a one-time manual step — stop
          the session, delete the directory under `~/.kodi/addons` and its
          cached zip under `~/.kodi/addons/packages`, start it again.
          `~/.kodi/userdata` holds add-on settings and logins and must NOT be
          touched.

          Set false to hand every one of these back to Kodi and the UI, and
          accept that this file then describes a starting point rather than a
          state.
        '';
      };

      audioProfile = lib.mkOption {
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
          guiSettings entries are declared as one unit.

          The value is an ACP profile name as WirePlumber spells it. The
          `-extraN` suffix identifies the HDMI connector, so it is specific to
          which port the cable is in; `wpctl status` and
          `pw-dump | grep EnumProfile` list what a card actually offers, and
          `available=yes` on a surround profile depends on the EDID.
        '';
      };

      exe = lib.mkOption {
        type = lib.types.str;
        default = "/run/current-system/sw/bin/kodi-standalone";
        description = ''
          Binary the Steam shortcut launches. Deliberately a
          `/run/current-system/sw/bin` path and not a store path: Steam
          derives a non-Steam shortcut's app id from the exe string, so a
          path that changes on every rebuild would make Steam treat the entry
          as a brand-new game each time — new id, artwork gone, controller
          layout gone.

          `kodi-wayland` still installs its binary as plain `kodi`; there is
          no separate `kodi-wayland` executable.
        '';
      };

      arguments = lib.mkOption {
        type = lib.types.str;
        default = "--windowing=gbm";
        description = ''
          Launch options. `--windowing=gbm` is what Kodi's own
          `kodi-gbm.desktop` session entry uses, and it is the whole point of
          running the client as a session: in GBM mode Kodi talks to KMS
          directly, with no compositor in the way.

          That buys two things it cannot have as a window inside gamescope:
          it drives HDR itself rather than through gamescope's tone-mapping,
          and it can in principle change the display mode so a 23.976p film
          plays at 23.976 Hz instead of juddering against 60 Hz.

          The HDR half works — verified on ernst 2026-09-04, the TV lit its
          HDR badge during playback with the server doing no tone-mapping at
          all. The refresh-rate half does not, on this hardware, and it is
          worth being blunt about that because it was the headline argument
          for running Kodi as a session in the first place. See the client
          settings note below.

          The catch is that GBM mode has no device selection at all, which on
          a two-GPU box sends Kodi to the wrong card. That is solved by the
          udev rules under `services.udev.extraRules` below — read those
          before changing anything here, because this option only works at
          all because of them.
        '';
      };

      artwork = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = "${cfg.mediaClient.package}/share/icons/hicolor/scalable/apps/kodi.svg";
        defaultText = lib.literalExpression ''"''${package}/share/icons/hicolor/scalable/apps/kodi.svg"'';
        description = ''
          Source SVG the library icon and grid tile are rendered from. Steam's
          image loader does not read SVG, so both are rasterised at build
          time; the tile is the app logo centred on a dark backing, because
          the alternative Steam draws for art-less shortcuts is a grey box
          with the name in it.

          Set to null to install the shortcut with no artwork — necessary if
          `package` is swapped for a client that does not ship that path.
        '';
      };

      scaleFactor = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Qt scale factor applied when the client is launched from the gaming
          session, via `QT_SCALE_FACTOR`.

          Null for Kodi, which is not a Qt application and scales its own
          10-foot skin to whatever resolution it is given — the problem below
          simply does not arise. It is kept because it is real for any Qt or
          Electron client someone swaps in.

          Needed because the two sessions handle a 4K TV completely
          differently. The desktop scales the output (niri, the TV output at
          scale 2 — set by this role), so the client looks right there with
          no help. The
          gamescope session runs raw native resolution — nixpkgs starts it as
          `gamescope --steam -- steam -tenfoot`, with no `-W`/`-H` — and
          Steam's own Deck UI compensates internally. A Qt/QtWebEngine app
          dropped into that gets no such treatment and renders at true 3840
          pixels wide, which from a sofa is unreadable.

          So this is deliberately *not* set on the desktop entry, only on the
          Steam shortcut: setting it globally would double-scale the client
          on the desktop, which already scales it once.

          Set to null to launch the client unwrapped, e.g. on a 1080p TV where
          neither session needs the help.
        '';
      };

      remoteControl.enable = lib.mkEnableOption ''
        network remote control of the media client — opens Kodi's web
        interface and EventServer to the LAN, for phone remotes like Kore or
        Yatse.

        Off by default, and worth a deliberate decision for the same reason
        `autologin.enable` is: this role lands on a machine that also fronts
        the storage array. Kodi's web server is a full control surface — it
        can browse the library, start playback, and shut the machine down —
        so it must be given a username and password in Kodi's own settings
        (Services -> Control), not just exposed.

        KDE Connect / Valent is *not* an alternative here, though it looks
        like one. Its remote-input feature injects events into a desktop
        session through a compositor or the RemoteDesktop portal, and the
        media client runs on bare KMS with neither. Its media controls speak
        MPRIS, which Kodi does not expose. It works fine against the desktop
        arm, which is not where the films are
      '';

      steamShortcut.enable = lib.mkEnableOption ''
        a Steam library entry for the media client, so it is launchable from
        inside Big Picture.

        Off by default, because the client is its own session arm — reached
        with `clanarchy-session-select kodi` rather than from Steam's
        library. The two are close to mutually exclusive in practice: a GBM
        build talks to KMS directly and is not a Wayland client, so it cannot
        run as a window inside gamescope at all. Enabling this alongside the
        default `package` would produce a library entry that fails to start.

        Worth turning on only with a `package` and `exe` swapped for a
        windowed build — and then think twice, because two ways to launch the
        same client with different picture quality is a trap for whoever else
        uses the TV
      '';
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

    screenLocker.enable = lib.mkEnableOption ''
      the screen lock in the desktop arm (Noctalia's, via swayidle).

      Off by default, because on a TV it locks you out rather than securing
      anything. The fleet's desktop locks after five idle minutes and on
      every suspend, and then demands the
      couch user's password — which on this fleet is a clan var nobody has
      memorised, typed on whatever input device happens to be in the room.
      Meanwhile it guards nothing: with `autologin.enable` the machine already
      hands that session to anyone who walks up and presses power, so the
      locker only ever stands between the sofa and a session it will give away
      on the next reboot anyway.

      Turn it on for a couch machine that is somewhere semi-public *and* has
      autologin off, where the lock is a real boundary rather than a puzzle
    '';
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.defaultSession == "bigscreen" -> cfg.bigscreen.enable;
        message = ''
          clanarchy.roles.htpc.defaultSession = "bigscreen" requires
          clanarchy.roles.htpc.bigscreen.enable = true — otherwise the
          container the boot dispatcher would start does not exist.
        '';
      }
      {
        assertion = cfg.defaultSession == "kodi" -> cfg.mediaClient.enable;
        message = ''
          clanarchy.roles.htpc.defaultSession = "kodi" requires
          clanarchy.roles.htpc.mediaClient.enable = true — otherwise the
          machine boots into a session arm whose binary is not installed.
        '';
      }
    ];

    # ── The desktop arm: niri + Noctalia ──────────────────────────────────
    #
    # Plasma until 2026-11-04. The role owns the decision; modules/desktop/
    # niri.nix owns the compositor, UWSM, portals and the shared Home Manager
    # config — the same desktop jens and miralda run. (DrKonqi's coredump
    # fork bomb, which this block used to defuse, left with Plasma.)
    clanarchy.desktop.niri.enable = true;

    # The display manager stays SDDM, as it was under kde.nix: autologin,
    # relogin and the wrapper session below are all written against it.
    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
    };

    # niri.nix brings modules/desktop/desktop-common.nix, written for the
    # laptops. Two of its pieces must not land on a server:
    #
    #   regreet   a second display manager, fighting SDDM for tty1;
    #   the `05-networkmanager-owned` networkd rule, which marks EVERY
    #             physical ethernet/wlan link Unmanaged for systemd-networkd so
    #             that NetworkManager can have it.  ernst's uplink and bridge
    #             ports are networkd's (machines/ernst/networking.nix); with
    #             that rule active the machine drops off the network at boot.
    #
    # NetworkManager itself was already enabled here (kde.nix did the same),
    # held off ernst's links by networking.networkmanager.unmanaged.
    services.displayManager.regreet.enable = lib.mkForce false;
    clanarchy.desktop.networkManagerOwnsLinks = false;

    # The couch user gets a Home Manager config, so the shared niri/Noctalia
    # modules (home-manager.sharedModules, from niri.nix) have someone to
    # configure. Home is rolled back on boot; HM re-links it each activation,
    # and the dot-directories that matter are persisted in machines/ernst/htpc.nix.
    # Home Manager activates AS the user, and registers the generation (its
    # GC root and profile link) through nix-daemon. The server role limits
    # the daemon to @wheel (modules/roles/server.nix), so on ernst
    # home-manager-go.service died at
    #   error: cannot open connection to remote store 'daemon':
    #          Connection reset by peer
    # and the desktop arm came up without its niri/Noctalia config.
    #
    # The couch user ONLY, appended to that list rather than replacing it:
    # this lets one more account talk to the daemon, and does not undo the
    # hardening for anyone else. It grants no trusted-user rights.
    nix.settings.allowed-users = [cfg.user];

    home-manager.users.${cfg.user} = {lib, ...}: {
      # The couch profile shared with birte's deck: visible dock, no
      # KeePassXC or Nextcloud. lgo's bar and look come via `lgoLayout` in
      # noctalia-hm.nix and modules/desktop/niri-look.nix.
      imports = [../desktop/couch-hm.nix];

      home.username = cfg.user;
      home.homeDirectory = config.users.users.${cfg.user}.home;
      home.stateVersion = "25.11";

      programs.niri.settings =
        {
          # The TV. Under Plasma it ran at scale 2 (see mediaClient.scaleFactor);
          # niri's own guess from a 4K TV's reported size is far smaller.
          outputs."HDMI-A-1".scale = 2.0;
        }
        // lib.optionalAttrs (cfg.display.gpuPciAddress != null) {
          # Render on the TV's card. The udev rules below deny the couch user
          # every OTHER card, and niri's default pick is the boot GPU — the
          # iGPU on ernst. By-path, never renderDN: card numbering is inverted
          # on this board and may flip (see waitForDisplay).
          debug.render-drm-device = "/dev/dri/by-path/pci-${cfg.display.gpuPciAddress}-render";
        };

      # NO IDLE HANDLING AT ALL unless the lock is asked for (screenLocker).
      #
      # Not just no lock: no monitor power-off either. The shared desktop
      # (noctalia-hm.nix) turns the outputs off after 5.5 idle minutes, and on
      # a TV that is a trap. The output goes dark, the TV sees no signal on its
      # HDMI input — and picking that input with the TV's remote is not input
      # to ernst, so nothing ever wakes it. Hit 2026-11-04: "the TV does not
      # want to switch to HDMI 2" with niri sitting on a powered-off output.
      # Kodi and Big Picture never blanked the screen either. The TV's own
      # power saving is what handles a picture nobody is watching.
      services.swayidle.enable = lib.mkIf (!cfg.screenLocker.enable) (lib.mkForce false);
    };

    # Bigscreen mode. The role holds the couch-user identity; the desktop
    # module owns the container and the GPU plumbing.
    clanarchy.desktop.bigscreen = lib.mkIf cfg.bigscreen.enable {
      enable = true;
      user = cfg.user;
      inherit
        (cfg.bigscreen)
        uid
        gid
        extraPackages
        ;
      gpu.pciAddress = cfg.bigscreen.gpu.pciAddress;
    };

    # Phone-remote access to the media client.
    #
    # Kodi binds all three of these to localhost until its own "allow remote
    # control from other systems" setting is on, so opening the ports is
    # necessary but not sufficient — the toggle in Services -> Control is the
    # other half, and it is runtime state in ~/.kodi rather than something
    # this module can set.
    #
    #   8080/tcp  web interface + JSON-RPC over HTTP — what Kore and Yatse use
    #   9090/tcp  raw JSON-RPC, for clients that prefer the socket transport
    #   9777/udp  EventServer, which is how those apps send key presses
    #
    # Discovery needs no port of its own: the fleet already runs Avahi
    # (modules/networking/mdns.nix) and Kodi advertises over it.
    networking.firewall = lib.mkIf (cfg.mediaClient.enable && cfg.mediaClient.remoteControl.enable) {
      allowedTCPPorts = [8080 9090];
      allowedUDPPorts = [9777];
    };

    # Hand the couch session exactly one GPU: the TV's.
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
    services.udev.extraRules = lib.mkIf (cfg.display.gpuPciAddress != null) ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", TAG-="uaccess", GROUP="root", MODE="0660"
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ENV{ID_PATH}=="pci-${cfg.display.gpuPciAddress}", TAG+="uaccess", GROUP="video", MODE="0660"
    '';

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

    # Hold the TV's audio card on one profile — see mediaClient.audioProfile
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
    services.pipewire.wireplumber.extraConfig."52-htpc-tv-audio-profile" = lib.mkIf (cfg.display.gpuPciAddress != null && cfg.mediaClient.audioProfile != null) {
      "monitor.alsa.rules" = [
        {
          matches = [{"device.name" = tvAudioCardName;}];
          actions.update-props = {
            "api.acp.auto-profile" = false;
            "device.profile" = cfg.mediaClient.audioProfile;
          };
        }
      ];
    };

    # The desktop's screen lock is handled in the couch user's Home Manager
    # config above (screenLocker.enable). It replaced an /etc/xdg/kscreenlockerrc
    # kiosk lock while the desktop arm was Plasma.

    # Wireless controller support.
    #
    # xpadneo is a kernel module and the radio is host hardware, so both are
    # necessarily host-side even though the session that consumes the pad may
    # be containerised: a container shares the host kernel and cannot load a
    # driver of its own. What crosses the boundary is the resulting evdev
    # node — /dev/input is already bound into the Bigscreen container, so a
    # controller paired here shows up there with no further plumbing.
    hardware.bluetooth = lib.mkIf cfg.controller.enable {
      enable = true;
      # A TV appliance should not need someone to run `bluetoothctl power on`
      # after every reboot before the pad works.
      powerOnBoot = true;
    };

    hardware.xpadneo.enable = lib.mkIf cfg.controller.enable true;

    # Steam + Proton-GE.  `persistenceDirectories` keeps its default
    # ([ ".steam" ]): HTPC machines are impermanent like the rest of the
    # fleet — home is rolled back on boot — so the Steam runtime bootstrap
    # genuinely does need declaring.  The remaining per-user paths
    # (.config, .local/share, .local/state, .cache) are declared by the
    # machine's user module, which is also where the library symlink lives.
    clanarchy.gaming = {
      enable = true;
      user = cfg.user;

      # Put the media client in the Steam library. Steam keeps non-Steam
      # shortcuts in a binary blob under a directory named after the account's
      # steamid — unknowable at build time — so this is a runtime merge rather
      # than a file we can write; modules/gaming-shortcuts.nix has the detail.
      #
      # And a "Media Mode" entry, which is not the client but the SWITCH to
      # its session arm: before it, the only way from Big Picture into Kodi
      # was `clanarchy-session-select kodi` over SSH. It writes a request and
      # exits; gamescope is torn down from outside (see requestFile).
      # THE OTHER DIRECTION.  With `steamShortcut` off, the media client's
      # own entry must not be in the library at all — and `shortcuts` never
      # removes, so an entry left from when it was on stays and keeps
      # launching the client INSIDE gamescope.  On ernst that was an entry
      # called "Kodi" running `kodi -fs`: X11 through Xwayland, a 2048x1152
      # window at a fixed 59.9 Hz upscaled to 4K, no refresh-rate switching
      # and no VAAPI.  Films stuttered badly enough to be unwatchable
      # (2026-11-06), while "Media Mode", one tile over, gives the GBM
      # session with every mode the TV offers.  Same tile art, same tag.
      removedShortcuts =
        lib.optional (cfg.mediaClient.enable && !cfg.mediaClient.steamShortcut.enable)
        cfg.mediaClient.name;

      shortcuts =
        lib.optional cfg.mediaClient.enable {
          name = "Media Mode";
          exe = "/run/current-system/sw/bin/clanarchy-session-request";
          arguments = "kodi";
          tags = ["Media"];
          icon =
            if cfg.mediaClient.artwork == null
            then null
            else mediaArtwork.icon;
          coverArt =
            if cfg.mediaClient.artwork == null
            then null
            else mediaArtwork.cover;
        }
        ++ lib.optional (cfg.mediaClient.enable && cfg.mediaClient.steamShortcut.enable) {
          inherit (cfg.mediaClient) name arguments;
          exe = mediaClientShortcutExe;
          tags = ["Media"];
          icon =
            if cfg.mediaClient.artwork == null
            then null
            else mediaArtwork.icon;
          coverArt =
            if cfg.mediaClient.artwork == null
            then null
            else mediaArtwork.cover;
        };
    };

    # The stock gamescope Steam session from nixpkgs — no Jovian.
    programs.steam.gamescopeSession.enable = true;

    # nixpkgs builds the launcher as
    #   gamescope --steam ${args} -- steam ${steamArgs}
    # so this lands before the `--`, i.e. as a gamescope flag rather than a
    # Steam one. See programs/steam.nix in nixpkgs.
    programs.steam.gamescopeSession.args = lib.mkIf cfg.display.hdr.enable ["--hdr-enabled"];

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

        # NO "osmc-skin" ENTRY. It was here for the CC-BY-NC-SA clause while
        # this role shipped that skin; the skin was removed 2026-09-07 (see
        # mediaClient.addons) and the exemption went with it. Do not re-add
        # one without re-adding the package — an unfree allowance for
        # something nothing builds is a permission nobody can account for.
      ];

    # Point the display manager at the wrapper session rather than at
    # "steam" or "niri" directly; the wrapper decides at launch.
    services.displayManager.sessionPackages = [sessionFile];
    services.displayManager.defaultSession = "clanarchy-htpc";

    services.displayManager.autoLogin = lib.mkIf cfg.autologin.enable {
      enable = true;
      user = cfg.user;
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
    systemd.services.display-manager.serviceConfig.ExecStopPost = [
      "${pkgs.systemd}/bin/loginctl terminate-user ${cfg.user}"
    ];

    # Autologin again when a session ends, rather than once per display-manager
    # start.
    #
    # SDDM's default (Relogin=false) is right for a desktop: log out, get the
    # greeter. On an appliance it is a one-way door — any session exit, whether
    # a crash or Steam's own "Exit" item, parks the TV on a login form that
    # nobody in the living room has a keyboard for, and it stays there until
    # someone SSHes in and restarts the display manager. That is exactly what
    # ernst was found doing on 2026-08-19: autologin had worked, the session
    # died against a dark TV, and the greeter sat on tty1 for hours.
    #
    # Paired with waitForDisplay above, which is what keeps this from becoming
    # a hot crash-relogin loop while the TV is off — the session blocks instead
    # of exiting, so there is nothing to relogin.
    services.displayManager.sddm.autoLogin.relogin = lib.mkIf cfg.autologin.enable true;

    # The media client is installed system-wide (not just into the session)
    # so it shows up in the desktop's launcher too, and so `mediaClient.exe` can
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
      ]
      ++ lib.optional cfg.mediaClient.enable mediaLauncher
      ++ lib.optionals cfg.mediaClient.enable (map (f: f.bin) (lib.attrValues kodiSwitchers))
      ++ lib.optional cfg.mediaClient.enable cfg.mediaClient.package
      ++ lib.optional (cfg.mediaClient.enable && cfg.mediaClient.scaleFactor != null) mediaClientTvLauncher;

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
      # The breaker's working directory. Only the directory is declared: the
      # two files inside it are created on demand and are meaningless when
      # absent, so there is no equivalent of the `f` seed above — and on tmpfs
      # the whole thing is recreated each boot, which is the reset.
      ++ lib.optional cfg.crashLoop.enable
      "d ${runDir} 0755 ${cfg.user} ${config.users.users.${cfg.user}.group} -";

    # The media client's own state. Home is rolled back on every boot, and
    # Kodi keeps the Jellyfin add-on, the paired server, the login and every
    # setting under ~/.kodi — so without this the client is a fresh install
    # after each reboot and someone re-adds the server from the sofa.
    environment.persistence."/persist".users.${cfg.user} = lib.mkIf (cfg.mediaClient.enable && cfg.mediaClient.persistenceDirectories != []) {
      directories = cfg.mediaClient.persistenceDirectories;
    };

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

    # Kodi's selected skin, repaired when it points at something that is not
    # installed.
    #
    # WHY THIS EXISTS. Kodi stores the active skin in ~/.kodi as runtime
    # state, and it is the one setting whose failure removes the means of
    # fixing it: a skin that draws an unusable UI cannot be changed from
    # inside the UI it draws. That happened on ernst with `osmc-skin` on
    # 2026-09-07 — the skin was removed from this role in response, and
    # removing the PACKAGE does not touch the SETTING, so without this unit
    # the next boot would come up naming a skin that is no longer there.
    #
    # Kodi does have its own fallback for a missing skin, and it is not
    # trustworthy for this: it can present a modal on a machine whose input
    # is a remote, which is the same trap one layer down.
    #
    # WHAT IT DOES, AND WHAT IT DELIBERATELY DOES NOT. It rewrites
    # `lookandfeel.skin` to `skin.estuary` ONLY when the currently-named skin
    # has no directory in either the Kodi package or ~/.kodi/addons. It is a
    # DANGLING-REFERENCE REPAIR, not a pin:
    #
    #   - install Arctic Reborn (or any other) from Kodi's add-on browser and
    #     select it, and this leaves it alone forever, because it exists;
    #   - name a skin that was never installed or has been removed, and this
    #     puts the UI back so the choice can be made again.
    #
    # A pin would be the wrong tool. The skin is a taste decision made from
    # the sofa, and no skin but Estuary can be expressed in this file anyway
    # (see mediaClient.addons).
    #
    # `skin.estuary` is Kodi's built-in default, shipped inside the binary's
    # own addon directory and impossible to uninstall, so the fallback cannot
    # itself dangle.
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

    systemd.services.clanarchy-kodi-skin-repair = lib.mkIf cfg.mediaClient.enable {
      description = "Reset Kodi's skin when it names one that is not installed";

      # Same wiring and the same reasoning as clanarchy-steam-shortcuts in
      # modules/gaming-shortcuts.nix: pulled in by the display manager as well
      # as multi-user, and NOT RemainAfterExit, so that a `systemctl restart
      # display-manager` re-runs it. That is exactly when it is wanted — the
      # session is down, so guisettings.xml is safe to touch, and a redeploy
      # that removed a skin has just landed. Otherwise it would take a full
      # reboot to recover a trapped session.
      wantedBy = ["multi-user.target" "display-manager.service"];
      before = ["display-manager.service"];

      # tmpfiles as well as local-fs: ~/.kodi is restored by impermanence and
      # persistenceDirectories above, so running before those have been set up
      # means editing a guisettings.xml that is about to be replaced.
      after = ["local-fs.target" "systemd-tmpfiles-setup.service"];

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = config.users.users.${cfg.user}.group;
        ExecStart = lib.getExe (pkgs.writeShellApplication {
          name = "clanarchy-kodi-skin-repair";
          runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.gnugrep];
          text = ''
            settings="$HOME/.kodi/userdata/guisettings.xml"

            # No profile yet: a first boot, or a rollback that has not run
            # Kodi since. Nothing to repair, and creating the file here would
            # hand Kodi a config it did not write.
            [ -f "$settings" ] || exit 0

            current=$(sed -n 's:.*<setting id="lookandfeel.skin"[^>]*>\([^<]*\)</setting>.*:\1:p' \
                        "$settings" | head -1)
            [ -n "$current" ] || exit 0

            # Estuary is inside the Kodi binary's own addon dir and always
            # present; short-circuit so the common case does no work.
            [ "$current" = "skin.estuary" ] && exit 0

            # Two places a skin can legitimately live: built into the wrapped
            # package, or installed at runtime by the user.
            if [ -d "${cfg.mediaClient.package}/share/kodi/addons/$current" ] \
               || [ -d "$HOME/.kodi/addons/$current" ]; then
              echo "kodi skin '$current' is installed; leaving it alone"
              exit 0
            fi

            echo "kodi skin '$current' is not installed - resetting to skin.estuary"
            # Written aside and renamed: Kodi reads this file at start, and a
            # half-written one is a profile reset.
            tmp=$(mktemp "$settings.XXXXXX")
            trap 'rm -f "$tmp"' EXIT
            sed 's:\(<setting id="lookandfeel.skin"[^>]*>\)[^<]*\(</setting>\):\1skin.estuary\2:' \
              "$settings" > "$tmp"
            chmod --reference="$settings" "$tmp"
            mv -f "$tmp" "$settings"
            trap - EXIT
          '';
        });
      };
    };

    # The Kodi settings this role owns, re-asserted before every session start.
    #
    # A PIN, NOT A REPAIR — the opposite of the skin unit directly above, and
    # the difference is deliberate. The skin is a taste decision made from the
    # sofa, so that unit only fixes dangling references and otherwise leaves
    # whatever was chosen alone. These are not taste: each is a value the
    # machine needs in order to behave the way this file says it does, so this
    # one re-asserts them and does not care what the UI last wrote.
    #
    # WHAT IT IS DEFENDING AGAINST IS SILENCE. Every setting in the baseline
    # fails quietly when wrong — a declared add-on that is not the running
    # add-on, a decoder that returns no picture while audio plays fine, a
    # refresh-rate switch that aborts the player. None of them errors, `nix`
    # still builds what is declared, and ~/.kodi is persisted, so a wrong
    # value outlives the rebuild that should have fixed it.
    #
    # ONLY WHEN THE SESSION IS DOWN, which is the whole reason this is
    # possible at all. Kodi READS guisettings.xml at start and REWRITES it
    # from memory at exit, so editing it under a running Kodi writes to a file
    # about to be overwritten — which is why this file long claimed these
    # settings could not be declared. Ordered before display-manager.service,
    # with the same not-RemainAfterExit wiring as the skin unit, a `systemctl
    # restart display-manager` re-runs it at exactly the moment it is safe.
    systemd.services.clanarchy-kodi-guisettings = lib.mkIf (cfg.mediaClient.enable
      && cfg.mediaClient.pinGuiSettings
      && effectiveGuiSettings != {}) {
      description = "Apply the Kodi settings this role declares, before the session starts";

      wantedBy = ["multi-user.target" "display-manager.service"];
      before = ["display-manager.service"];
      after = ["local-fs.target" "systemd-tmpfiles-setup.service"];

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = config.users.users.${cfg.user}.group;
        ExecStart = lib.getExe (pkgs.writeShellApplication {
          name = "clanarchy-kodi-guisettings";
          runtimeInputs = [pkgs.coreutils pkgs.gnused pkgs.gnugrep];
          text = ''
            settings="$HOME/.kodi/userdata/guisettings.xml"

            # No profile yet. Same reasoning as the skin unit: creating this
            # file here would hand Kodi a config it did not write. Kodi
            # authors it on first exit and this runs again next start.
            [ -f "$settings" ] || exit 0

            apply() {
              id="$1"; want="$2"

              # The id goes into a sed ADDRESS and the value into a sed
              # REPLACEMENT, so each needs its own escaping. Setting ids are
              # dotted ("general.addonupdates"), and an unescaped dot is
              # "any character" — harmless here only by luck. Values can
              # legitimately contain the delimiter and `&`: the audio device
              # is written as
              #   PIPEWIRE:alsa_output.pci-...|Navi 31 HDMI/DP Audio...
              # which carries both `:` and `|`, so no choice of delimiter
              # escapes this by itself.
              idre=$(printf '%s' "$id" | sed 's:[].[^$*\\/]:\\&:g')

              # XML-escape the value BEFORE anything else. This file is XML
              # and a bare `&` makes it unparseable, which Kodi treats as a
              # corrupt profile and resets — a worse outcome than the wrong
              # setting, and one the non-empty guard below cannot catch
              # because the file is the right size and complete garbage.
              # Escaping is invisible in the common cases ("2", "false") and
              # load-bearing the first time a value carries an ampersand.
              # `&` first: escaping it after `<` would re-escape the `&` in
              # the `&lt;` just written.
              xml=$(printf '%s' "$want" | sed -e 's:&:\&amp;:g' -e 's:<:\&lt;:g' -e 's:>:\&gt;:g')

              # Then escape for sed's REPLACEMENT side, which is a separate
              # problem: values legitimately contain the delimiter and `&`.
              # The audio device is written as
              #   PIPEWIRE:alsa_output.pci-...|Navi 31 HDMI/DP Audio...
              # which carries both `:` and `|`, so no choice of delimiter
              # escapes this by itself.
              val=$(printf '%s' "$xml" | sed 's:[\\&:]:\\&:g')

              # Compared against the XML-escaped form, because that is what
              # is actually on disk — comparing the raw value would rewrite
              # an already-correct setting on every boot.
              current=$(sed -n "s:.*<setting id=\"$idre\"[^>]*>\([^<]*\)</setting>.*:\1:p" \
                          "$settings" | head -1)
              [ "$current" = "$xml" ] && return 0

              tmp=$(mktemp "$settings.XXXXXX")
              trap 'rm -f "$tmp"' RETURN

              if [ -n "$current" ]; then
                echo "kodi $id is '$current' - setting to '$xml'"
                # The whole element is replaced, not just the text: Kodi
                # writes `default="true"` on a setting still at its default,
                # and leaving that attribute on a non-default value makes
                # Kodi ignore the value and use the built-in default.
                sed "s:<setting id=\"$idre\"[^>]*>[^<]*</setting>:<setting id=\"$id\">$val</setting>:" \
                  "$settings" > "$tmp"
              else
                echo "kodi $id absent - inserting it as '$xml'"
                # Inserted directly after the root open tag rather than
                # before the close: guisettings.xml is NOT a flat list —
                # nested blocks (<viewstates>, <audio>) follow the <setting>
                # elements, and an entry appended after those is harder to
                # read and easy to mistake for a child of one of them.
                sed "0,\:<settings[^>]*>:s::&\n    <setting id=\"$id\">$val</setting>:" \
                  "$settings" > "$tmp"
              fi

              # Non-empty guard before the rename. A sed that matched
              # nothing still produces a file; one that failed mid-write
              # produces a truncated one, and a truncated guisettings.xml is
              # a profile reset — the exact trap the skin unit warns about.
              [ -s "$tmp" ] || { echo "refusing to install an empty guisettings.xml" >&2; return 1; }

              chmod --reference="$settings" "$tmp"
              mv -f "$tmp" "$settings"
            }

            ${lib.concatStringsSep "\n" (lib.mapAttrsToList
              (id: value: "apply ${lib.escapeShellArg id} ${lib.escapeShellArg value}")
              effectiveGuiSettings)}
          '';
        });
      };
    };

    # Kodi's joystick add-on on its udev driver, not the "Linux" (js) one.
    #
    # The js driver opens /dev/input/jsN once and never notices the device
    # going away. A Bluetooth pad that drops and reconnects comes back as a
    # NEW node, and Kodi keeps reading the dead one — "failed to read
    # joystick ... (No such device)" every few milliseconds, and no input
    # until Kodi restarts. MEASURED on ernst 2026-11-12: the pad reconnected
    # three times in fifteen minutes and Kodi lost it each time. The udev
    # driver follows hotplug: the same drop was unregistered and the pad
    # re-registered five seconds later.
    #
    # Same timing as the guisettings unit, and the same reason. The file
    # holds this one setting, so it is written whole instead of patched.
    systemd.services.clanarchy-kodi-joystick = lib.mkIf (cfg.mediaClient.enable && cfg.controller.enable) {
      description = "Put Kodi's joystick add-on on the udev driver, before the session starts";

      wantedBy = ["multi-user.target" "display-manager.service"];
      before = ["display-manager.service"];
      after = ["local-fs.target" "systemd-tmpfiles-setup.service"];

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = config.users.users.${cfg.user}.group;
        ExecStart = lib.getExe (pkgs.writeShellApplication {
          name = "clanarchy-kodi-joystick";
          runtimeInputs = [pkgs.coreutils pkgs.gnugrep];
          text = ''
            # No profile yet: Kodi creates ~/.kodi on first start, and the
            # unit runs again before the next one.
            [ -d "$HOME/.kodi/userdata" ] || exit 0

            dir="$HOME/.kodi/userdata/addon_data/peripheral.joystick"
            file="$dir/settings.xml"
            # 1 = Udev in the add-on's option list (0 = Linux, 2 = None).
            grep -qs '<setting id="driver_linux">1</setting>' "$file" && exit 0

            mkdir -p "$dir"
            printf '<settings version="2">\n    <setting id="driver_linux">1</setting>\n</settings>\n' > "$file.tmp"
            mv -f "$file.tmp" "$file"
            echo "kodi peripheral.joystick driver set to udev"
          '';
        });
      };
    };

    # Kodi favourites that switch session — "Desktop" and "Gaming Mode".
    #
    # Kodi's only in-UI way out was its power menu's Exit, which lands in Big
    # Picture; reaching the desktop took a second hop through Steam's "Switch
    # to Desktop". These two sit in Kodi's Favourites and go straight there,
    # through the request file (see requestFile: Kodi is about to be killed,
    # so it must not run the switcher itself).
    #
    # Same timing as the guisettings unit and for the same reason: Kodi reads
    # favourites.xml at start and rewrites it when favourites are edited, so
    # it is only touched while the session is down.
    #
    # MERGED, NOT OWNED. Entries are keyed by name: these two are added if
    # missing and corrected if their command drifted; every other favourite
    # in the file is left alone. Unlike guisettings.xml, creating the file is
    # fine — Kodi has none until the first favourite exists, and an absent
    # file is exactly the state this fills.
    systemd.services.clanarchy-kodi-favourites = lib.mkIf cfg.mediaClient.enable {
      description = "Add the session-switch favourites to Kodi, before the session starts";

      wantedBy = ["multi-user.target" "display-manager.service"];
      before = ["display-manager.service"];
      after = ["local-fs.target" "systemd-tmpfiles-setup.service"];

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = config.users.users.${cfg.user}.group;
        ExecStart = lib.getExe (pkgs.writeShellApplication {
          name = "clanarchy-kodi-favourites";
          runtimeInputs = [pkgs.coreutils pkgs.gnugrep];
          text = ''
            fav="$HOME/.kodi/userdata/favourites.xml"
            mkdir -p "$(dirname "$fav")"
            [ -s "$fav" ] || printf '<favourites>\n</favourites>\n' > "$fav"

            ensure() {
              name="$1"; line="$2"
              # Already exactly right: leave the file (and its mtime) alone.
              grep -qxF "$line" "$fav" && return 0

              tmp=$(mktemp "$fav.XXXXXX")
              trap 'rm -f "$tmp"' RETURN
              # Drop a stale entry of ours (same name, other command), then
              # add the current one just before the closing tag.
              grep -vF "<favourite name=\"$name\"" "$fav" \
                | grep -vxF '</favourites>' > "$tmp" || true
              printf '%s\n</favourites>\n' "$line" >> "$tmp"
              grep -qF '<favourites' "$tmp" \
                || { echo "refusing to install a favourites.xml without its root" >&2; return 1; }
              chmod --reference="$fav" "$tmp"
              mv -f "$tmp" "$fav"
              echo "kodi favourite '$name' set"
            }

            ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: f: "ensure ${lib.escapeShellArg name} ${lib.escapeShellArg
              "    <favourite name=\"${name}\" thumb=\"${f.thumb}\">System.Exec(&quot;/run/current-system/sw/bin/${f.bin.name}&quot;)</favourite>"}")
            kodiSwitchers)}
          '';
        });
      };
    };

    # Boot dispatcher.
    #
    # The other two arms are display-manager sessions, so graphical.target
    # brings them up on its own.  Bigscreen is a container that must instead
    # replace the display manager, and `services.displayManager.defaultSession`
    # is a build-time value that cannot express "no DM at all today".  So the
    # choice is re-applied once at boot from the same state file the switcher
    # writes, which also makes the machine come back up in the mode it was
    # left in after a reboot.
    systemd.services.clanarchy-htpc-boot = lib.mkIf cfg.bigscreen.enable {
      description = "Apply the persisted HTPC session choice at boot";
      wantedBy = ["multi-user.target"];
      after = ["systemd-user-sessions.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [pkgs.systemd pkgs.coreutils];
      # Only has to handle the container half now.  The display manager takes
      # care of itself: its start condition tests the same flag file, so in
      # bigscreen mode it is skipped rather than started-and-stopped, and this
      # no longer has to race it.
      script = ''
        mode="$(cat ${stateFile} 2>/dev/null || echo ${cfg.defaultSession})"

        # Reconcile the flag with the recorded mode, so a hand-edited state
        # file or a first boot with defaultSession = "bigscreen" still lines up.
        if [ "$mode" = bigscreen ]; then
          touch ${flagFile}
          systemctl start ${bigscreenUnit}
        else
          rm -f ${flagFile}
          systemctl stop ${bigscreenUnit} || true
        fi
      '';
    };

    # The display manager must not run while Bigscreen owns the GPU.
    #
    # A failed condition is not a failed unit: systemd records
    # "Condition check resulted in ... being skipped" and moves on, so
    # graphical.target still completes and nothing shows up in
    # `systemctl --failed`.
    systemd.services.display-manager.unitConfig =
      lib.mkIf cfg.bigscreen.enable {ConditionPathExists = "!${flagFile}";};

    # Host-side listener for session-change requests — from the Bigscreen
    # container, and from Steam's "Media Mode" entry (see requestFile).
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
      # which rejects anything outside the known session names. The container
      # gains no capability it did not already have from a host login; it just
      # gains a way to ask from where it actually is.
      script = ''
        req="$(cat ${requestFile} 2>/dev/null || true)"
        : > ${requestFile} || true

        [ -n "$req" ] || exit 0
        exec ${sessionSelect}/bin/clanarchy-session-select "$req"
      '';
    };

    # Let the couch user manage *only* the display manager and, when the
    # bigscreen arm is built, its container. Narrower than adding them to
    # wheel or handing out a blanket systemd sudo rule.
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
