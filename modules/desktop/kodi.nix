# Kodi — the couch media client, shared by ernst (a session arm of the couch
# switcher, modules/roles/htpc.nix, on bare KMS: windowing "gbm") and birte
# (a window inside Jovian's gamescope and Plasma Bigscreen: "wayland").
#
# Imported by the machines that use it; inert until a machine sets
# `clanarchy.desktop.kodi.enable`. What it owns: the package and its add-ons,
# the settings it pins and repairs before every session start (skin,
# guisettings, the joystick driver, favourites), ~/.kodi's persistence, the
# phone-remote ports, and its Steam library entry. What it does NOT own:
# which GPU and audio card it gets on ernst — those are the TV's, in htpc.nix.
#
# Moved out of modules/roles/htpc.nix (its `mediaClient` options) 2026-12;
# the reasoning in the comments below is unchanged from there, so "this
# role" in them means this module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.desktop.kodi;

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
    src = cfg.artwork;
    label = lib.escapeShellArg cfg.name;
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
  # Anything added to addons must come from the selector's own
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
  kodiBase =
    (
      if cfg.windowing == "gbm"
      then pkgs.kodi-gbm
      else pkgs.kodi-wayland
    ).overrideAttrs (old: {
      patches = (old.patches or []) ++ [./kodi/kodi-pr27320-python-threadstate.patch];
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
  # exe is: the Steam app id is derived from the exe string, so a
  # store path that moves each rebuild would orphan the library entry.
  # The client with its own `kodi.desktop` marked NoDisplay — see
  # menuEntry.enable. Everything else is the package itself, symlinked.
  clientWithoutMenuEntry = pkgs.symlinkJoin {
    name = "${cfg.package.name}-no-menu-entry";
    paths = [cfg.package];
    postBuild = ''
      # A directory symlinked whole from the package cannot be written
      # into; turn each level into a real directory of links first.
      for d in $out/share $out/share/applications; do
        if [ -L "$d" ]; then
          t=$(readlink -f "$d")
          rm "$d"
          mkdir "$d"
          ln -s "$t"/* "$d"/
        fi
      done
      entry=$out/share/applications/kodi.desktop
      rm "$entry"
      sed '0,/^\[Desktop Entry\]$/s//[Desktop Entry]\nNoDisplay=true/' \
        ${cfg.package}/share/applications/kodi.desktop > "$entry"
      grep -qx 'NoDisplay=true' "$entry"
    '';
  };

  mediaClientTvLauncher = pkgs.writeShellApplication {
    name = "clanarchy-media-client-tv";
    text = ''
      export QT_SCALE_FACTOR=${cfg.scaleFactor}
      exec ${cfg.exe} "$@"
    '';
  };

  # Whatever the Steam entry should actually run — the wrapper when a scale
  # factor is configured, the client itself when it is not.
  mediaClientShortcutExe =
    if cfg.scaleFactor == null
    then cfg.exe
    else "/run/current-system/sw/bin/clanarchy-media-client-tv";

  # Kodi settings this role owns. See guiSettings for what each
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
  effectiveGuiSettings = baselineGuiSettings // cfg.guiSettings;
in {
  options.clanarchy.desktop.kodi = {
    enable = lib.mkEnableOption "Kodi, the couch media client";

    user = lib.mkOption {
      type = lib.types.str;
      example = "go";
      description = "The user Kodi runs as: its ~/.kodi is persisted, pinned and repaired.";
    };

    windowing = lib.mkOption {
      type = lib.types.enum ["gbm" "wayland"];
      default = "gbm";
      description = ''
        `gbm`: Kodi as its own session on bare KMS (ernst — HDR and the
        passthrough path without a compositor in the way). `wayland`: Kodi as
        a window, inside gamescope or Plasma Bigscreen (birte). A GBM build
        cannot run as a window at all.
      '';
    };

    favourites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          command = lib.mkOption {
            type = lib.types.str;
            description = "Program run by System.Exec, with no arguments (Kodi's own argument splitting is avoided entirely).";
          };
          thumb = lib.mkOption {
            type = lib.types.str;
            description = "Picture for the entry.";
          };
          priority = lib.mkOption {
            type = lib.types.int;
            default = 100;
            description = ''
              Position among the declared entries, lowest first. Declared
              entries always sit at the TOP of Kodi's Favourites, ahead of
              anything added by hand, so the session switches stay
              reachable however long the list grows.
            '';
          };
        };
      });
      default = {};
      description = "Entries merged into Kodi's Favourites by name (others are left alone): the session switches, on the couch machines.";
    };

    removedFavourites = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["Bigscreen"];
      description = ''
        Favourites to delete, by name — the way an entry this module once
        declared leaves the menu again (`favourites` only adds and corrects).
        Matching is by name, so a hand-made favourite of the same name goes
        too.
      '';
    };

    joystick.udevDriver.enable =
      lib.mkEnableOption "the joystick add-on's udev driver, which follows a Bluetooth pad that reconnects"
      // {default = true;};

    steamArtwork = lib.mkOption {
      type = lib.types.nullOr (lib.types.attrsOf lib.types.package);
      readOnly = true;
      internal = true;
      default =
        if cfg.artwork == null
        then null
        else mediaArtwork;
      description = "The client's Steam icon and cover, rendered from `artwork`, for other library entries that should look like it (the couch role's Media Mode).";
    };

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
          (p.callPackage ./kodi/youtube-kodi.nix {})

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
          (p.callPackage ./kodi/mediathekview-kodi.nix {})

          # Immich (M22) — the household photo library on the TV.
          #
          # BUILT FROM THE SELECTOR'S OWN `p`, WHICH IS THE ENTIRE POINT OF
          # WRITING IT THIS WAY.  nixpkgs has no Immich add-on, so this is an
          # out-of-tree derivation (modules/desktop/kodi/immich-kodi.nix) — and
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
          (p.callPackage ./kodi/immich-kodi.nix {})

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
          (p.callPackage ./kodi/navidrome-kodi.nix {})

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
          (p.callPackage ./kodi/youtube-kodi.nix { })
          (p.callPackage ./kodi/mediathekview-kodi.nix { })
          (p.callPackage ./kodi/immich-kodi.nix { })
          (p.callPackage ./kodi/navidrome-kodi.nix { })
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
      default = kodiBase.withPackages cfg.addons;
      defaultText = lib.literalExpression "pkgs.kodi-gbm (with xbmc/xbmc#27320 backported) .withPackages config.clanarchy.desktop.kodi.addons";
      description = ''
        Media client to install. Kodi with the Jellyfin add-on, talking to
        the Jellyfin server ernst already runs in an nspawn container. The
        add-on set is `addons`.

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
    # machines/ernst/htpc.nix sets them via guiSettings, because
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
          `addons` is what actually runs. Without it Kodi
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
      default = "--windowing=${cfg.windowing}";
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
      default = "${cfg.package}/share/icons/hicolor/scalable/apps/kodi.svg";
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
        differently. The desktop scales the output (Umbriel, the TV output at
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

    menuEntry.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the client's own "Kodi" entry shows in desktop app menus.

        Off where the client is a session arm of its own (the couch role):
        there, the entry starts a SECOND, windowed Kodi inside the desktop,
        on the same profile as the session's. MEASURED on ernst 2026-12-23:
        started that way from Plasma Bigscreen, it segfaulted within two
        minutes (script.embuary.helper calling getInfoLabel during a skin
        reload). The way to Kodi from the desktop is the role's "Return to
        Media Mode" entry, which switches sessions.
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

  config = lib.mkIf cfg.enable {
    # Installed system-wide, so `exe` can be a stable /run/current-system/sw/bin
    # path rather than a store path that moves on every rebuild.
    environment.systemPackages =
      [
        (
          if cfg.menuEntry.enable
          then cfg.package
          else clientWithoutMenuEntry
        )
      ]
      ++ lib.optional (cfg.scaleFactor != null) mediaClientTvLauncher;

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
    networking.firewall = lib.mkIf cfg.remoteControl.enable {
      allowedTCPPorts = [8080 9090];
      allowedUDPPorts = [9777];
    };

    # The media client's own state. Home is rolled back on every boot, and
    # Kodi keeps the Jellyfin add-on, the paired server, the login and every
    # setting under ~/.kodi — so without this the client is a fresh install
    # after each reboot and someone re-adds the server from the sofa.
    environment.persistence."/persist".users.${cfg.user} = lib.mkIf (cfg.persistenceDirectories != []) {
      directories = cfg.persistenceDirectories;
    };

    # The client's own Steam library entry (merged by modules/gaming-shortcuts.nix
    # for `clanarchy.gaming.user`). With `steamShortcut` off the entry must not
    # be in the library at all — and `shortcuts` never removes, so an entry
    # left from when it was on stays and keeps launching the client INSIDE
    # gamescope. On ernst that was an entry called "Kodi" running `kodi -fs`:
    # X11 through Xwayland, a 2048x1152 window at a fixed 59.9 Hz upscaled to
    # 4K, no refresh-rate switching and no VAAPI. Films stuttered badly enough
    # to be unwatchable (2026-11-06).
    clanarchy.gaming.removedShortcuts = lib.optional (!cfg.steamShortcut.enable) cfg.name;
    clanarchy.gaming.shortcuts = lib.optional cfg.steamShortcut.enable {
      inherit (cfg) name arguments;
      exe = mediaClientShortcutExe;
      tags = ["Media"];
      icon =
        if cfg.artwork == null
        then null
        else mediaArtwork.icon;
      coverArt =
        if cfg.artwork == null
        then null
        else mediaArtwork.cover;
    };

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
    # (see addons).
    #
    # `skin.estuary` is Kodi's built-in default, shipped inside the binary's
    # own addon directory and impossible to uninstall, so the fallback cannot
    # itself dangle.
    systemd.services.clanarchy-kodi-skin-repair = {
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
            if [ -d "${cfg.package}/share/kodi/addons/$current" ] \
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
    systemd.services.clanarchy-kodi-guisettings = lib.mkIf (cfg.pinGuiSettings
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
    systemd.services.clanarchy-kodi-joystick = lib.mkIf cfg.joystick.udevDriver.enable {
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
    # in the file is kept, in its own order. Unlike guisettings.xml, creating
    # the file is fine — Kodi has none until the first favourite exists, and
    # an absent file is exactly the state this fills.
    #
    # AND PLACED FIRST. They used to be appended, so they ended up wherever
    # the list happened to end. On ernst 2026-12-23 "Gaming Mode" was 15th of
    # 16, behind fourteen MediathekView shows, and the couch user left Kodi
    # through its Exit (15 s of graceful shutdown) because the switch could
    # not be found. Kodi shows Favourites in file order, so the declared
    # entries are written right after the opening tag, sorted by `priority`.
    systemd.services.clanarchy-kodi-favourites = lib.mkIf (cfg.favourites != {} || cfg.removedFavourites != []) {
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
          runtimeInputs = [pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.diffutils];
          text = let
            declared =
              lib.sort (a: b: a.priority < b.priority || (a.priority == b.priority && a.name < b.name))
              (lib.mapAttrsToList (name: f: f // {inherit name;}) cfg.favourites);
            lineOf = f: "    <favourite name=\"${f.name}\" thumb=\"${f.thumb}\">System.Exec(&quot;${f.command}&quot;)</favourite>";
            # Every entry this unit manages, by name: the declared ones (re-placed)
            # and the removed ones (dropped). Never empty: the unit is only
            # defined when one of the two lists is not.
            managedNames = map (f: f.name) declared ++ cfg.removedFavourites;
            dropArgs = lib.concatMapStringsSep " " (n: "-e ${lib.escapeShellArg "<favourite name=\"${n}\""}") managedNames;
          in ''
            fav="$HOME/.kodi/userdata/favourites.xml"
            mkdir -p "$(dirname "$fav")"
            [ -s "$fav" ] || printf '<favourites>\n</favourites>\n' > "$fav"
            grep -qF '<favourites' "$fav" \
              || { echo "favourites.xml has no <favourites> root; leaving it alone" >&2; exit 1; }

            tmp=$(mktemp "$fav.XXXXXX")
            trap 'rm -f "$tmp"' EXIT
            {
              # Everything up to and including the opening tag (an XML
              # declaration, if Kodi ever writes one, stays where it is).
              sed -n '0,/<favourites/p' "$fav"
              ${lib.concatMapStringsSep "\n" (f: "printf '%s\\n' ${lib.escapeShellArg (lineOf f)}") declared}
              # Then every other entry, in its own order.
              sed '0,/<favourites/d' "$fav" \
                | grep -vF ${dropArgs} \
                | grep -vxF '</favourites>' || true
              printf '</favourites>\n'
            } > "$tmp"

            # Already right: leave the file (and its mtime) alone.
            if cmp -s "$tmp" "$fav"; then exit 0; fi

            chmod --reference="$fav" "$tmp"
            mv -f "$tmp" "$fav"
            trap - EXIT
            echo "kodi favourites updated: ${lib.concatMapStringsSep ", " (f: f.name) declared} first${lib.optionalString (cfg.removedFavourites != []) "; removed if present: ${lib.concatStringsSep ", " cfg.removedFavourites}"}"
          '';
        });
      };
    };
  };
}
