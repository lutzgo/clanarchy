# `go` — the couch user on ernst.
#
# ernst is primarily a headless NAS / VM host / GPU compute box; the HTPC
# stack is a second role layered on top (clanarchy.roles.htpc below and
# modules/roles/htpc.nix).  This file declares the user that role drives,
# the same way machines/birte/deck.nix declares `deck` for Jovian.
#
# Deliberately NOT in `wheel`: this account exists to sit in front of a TV.
# `roles/server.nix` sets `security.sudo.execWheelOnly`, so keeping `go` out
# of wheel means the living-room session cannot sudo even though the machine
# it runs on fronts the storage array.  The switcher doesn't need it — the
# session state dir is user-owned and the display-manager restart is granted
# by a narrow polkit rule in the role module.
{
  config,
  lib,
  pkgs,
  ...
}: {
  users.users.go = {
    isNormalUser = true;
    home = "/home/go";
    shell = pkgs.bashInteractive;
    # video/audio/input for the session; gamemode for gamescope's scheduling
    # hints.  No wheel, no networkmanager (ernst is networkd + wired).
    extraGroups = (import ../../lib/people.nix).wheelFor "go" ++ ["video" "audio" "input" "gamemode"];
    hashedPasswordFile =
      config.clan.core.vars.generators.go-password.files."hashed-password".path;
  };

  clan.core.vars.generators.go-password = {
    files."hashed-password" = {
      secret = true;
      neededFor = "users";
    };
    prompts."password" = {
      description = "Password for the go user (local login on the TV)";
      type = "hidden";
    };
    # Pipe via stdin so a leading '-' in the password isn't parsed as a flag.
    script = ''
      ${pkgs.mkpasswd}/bin/mkpasswd -m sha-512 -s < "$prompts/password" > "$out/hashed-password"
    '';
    runtimeInputs = [pkgs.mkpasswd];
  };

  # ernst rolls back BOTH zroot/root and zroot/home to @blank on every boot
  # (modules/zfs-impermanence.nix), so /home/go is wiped each time and only
  # what is declared here survives.  This is the fleet's normal posture and
  # is kept deliberately: the couch account's state stays auditable instead
  # of accumulating whatever Steam and Plasma happen to drop in $HOME.
  #
  # Everything Gaming Mode needs to not re-onboard on every reboot:
  environment.persistence."/persist".users.go = {
    directories = [
      ".config" # Plasma Bigscreen, gamescope + Steam client settings
      ".local/share" # Steam client data (the library itself is symlinked out, below)
      ".local/state" # systemd user state
      # ".steam" is contributed by clanarchy.desktop.gamescope (below).
      ".cache" # shader caches — re-derivable, but recompiling them on
      # every boot is exactly the stutter this box exists to avoid
    ];
  };

  # ── THE LIVING-ROOM AUDIO CHAIN, and the settings it forces ──────────────
  #
  # Declared here rather than in the modules because every value below is a
  # fact about ONE set of cables. The modules own the mechanism
  # (clanarchy.roles.htpc.display.audioProfile, clanarchy.desktop.kodi.guiSettings);
  # this owns the answer. The two are one unit: the profile renames the sink
  # the settings name.
  #
  #   ernst dGPU HDMI ──> FeinTech AX211 audio extractor ──> LG TV  (HDMI 2.1,
  #                              │                                  4K120 path)
  #                              └──> Yamaha YSP-5600  (HDMI **IN 1**)
  #                                        └──> LG TV, second input
  #
  # THE EXTRACTOR'S DIP SWITCHES ARE AT 000 — "copy video EDID, synthesise
  # 7.1 DTS/Dolby/HD audio". That is load-bearing and not the factory
  # position. At 111 (copy/copy) the GPU is offered whatever the TV claims,
  # which is what the extractor exists to stop: the LG advertises no DTS at
  # all and only 2-channel LPCM. Before/after on the ELD, measured:
  #
  #   111  4 SADs: LPCM 2ch, AC-3 6ch, E-AC3 8ch, TrueHD 8ch, no DTS
  #   000  7 SADs: + LPCM 8ch, + DTS 8ch, + DTS-HD 8ch, all to 192 kHz
  #
  # THE SOUNDBAR MUST BE ON HDMI **IN 1**, and this is worth writing down
  # because getting it wrong costs an evening: the YSP's other HDMI socket is
  # OUT (ARC), and an output into an output negotiates nothing. The failure
  # looks like a dead extractor — its Amp LED never lights — and survives
  # every eARC and DIP permutation you try, because none of them are the
  # problem. IN 1 is also the HDCP 2.2 port.
  #
  # eARC IS OFF ON THE EXTRACTOR, deliberately. eARC reverses the direction of
  # the Amp output: instead of extracting audio from ernst, the box waits for
  # a return feed from the TV. Nothing here can supply that — the YSP-5600 is
  # a 2015 HDMI 2.0 device, ARC only — and switching it on silences
  # everything, since the TV also drops its own speakers. It is only worth
  # having if the TV's OWN apps need to reach the soundbar. They do not; the
  # source is ernst.
  #
  # DTS IS NOT BITSTREAMED even though the EDID offers it. Kodi's PipeWire
  # sink reports AC3/E-AC3/TrueHD only, so DTS decodes to 7.1 LPCM instead —
  # which the soundbar takes happily. Hence dtspassthrough stays off; turning
  # it on would claim a path that does not exist.
  # Without this the sink comes up stereo and Kodi reports "No passthrough
  # capabilities" — no Atmos, no bitstreaming, and no error to explain it.
  clanarchy.roles.htpc.display.audioProfile = "output:hdmi-surround71-extra3";

  clanarchy.desktop.kodi = {
    enable = true;
    user = "go";
    guiSettings = let
      # Exactly as Kodi stores it: the PipeWire node name, "|", the display
      # name. Both halves must match a device Kodi enumerated, and the
      # `-extra3`/"(HDMI 4)" tail is the connector the cable is in — so this
      # and audioProfile above change together or not at all.
      device =
        "PIPEWIRE:alsa_output.pci-0000_03_00.1.hdmi-surround71-extra3"
        + "|Navi 31 HDMI/DP Audio Digital Surround 7.1 (HDMI 4)";
    in {
      # WHICH CONNECTOR KODI DRAWS ON. Runtime state until 2026-09-15,
      # when it stopped being enough.
      #
      # Kodi in GBM mode picks a CARD before it reads this: CDRMUtils::
      # OpenDrm takes the first DRM device with any connected connector,
      # and only then does FindConnector look for this name WITHIN that
      # card — falling back to any connected connector there if the name
      # is absent. ernst has two cards with outputs on them (the iGPU and
      # the dGPU the TV hangs off), so "first device with something
      # plugged in" is not a decision, it is a coin flip.
      #
      # It landed wrong on 2026-09-15. Same hardware, no hotplug in seven
      # days of uptime, two consecutive runs of the same binary:
      #
      #   Sep 14  using connector: HDMI-A-1  'LG Electronics' 'LG TV SSCR2'
      #   Sep 15  using connector: HDMI-A-2  'PNP(GLI)'       'GLKVM'
      #
      # — a KVM capture dongle on the iGPU's HDMI port. Kodi was fine:
      # skin loaded, PVR started, widgets populated, rendering every frame
      # into a dongle nobody was watching. FROM THE SOFA THAT IS A HANG,
      # and it was diagnosed as one twice before the log was read. The
      # setting was ALREADY "HDMI-A-1" at the time and was powerless,
      # because the wrong card had been chosen before it was consulted.
      #
      # So this pin does not fix that, and must not be mistaken for the
      # fix: what fixes it is having only one card with an output on it,
      # or having both outputs on the SAME card, where this name then
      # decides correctly. The pin's job is narrower and still worth
      # having — Kodi rewrites guisettings.xml on exit, so a single
      # fallback to the wrong connector would persist the wrong value and
      # survive every rebuild after it.
      #
      # IF THE TV GOES DARK WHILE KODI IS CLEARLY ALIVE, read
      # ~/.kodi/temp/kodi.log for `FindConnector` and `[display-info]`
      # before touching anything else. Those two lines name the screen it
      # is actually drawing on, and they answer in one second a question
      # that otherwise looks like a hung session.
      "videoscreen.monitor" = "HDMI-A-1";

      "audiooutput.audiodevice" = device;
      "audiooutput.passthroughdevice" = device;

      # 10 = AE_CH_LAYOUT_7_1. The enum is Kodi's own, from
      # share/kodi/system/settings/settings.xml in the package — read there,
      # not guessed, because the numbering has no relation to channel count.
      "audiooutput.channels" = "10";

      # THE MASTER GATE. With this false the per-codec toggles below are
      # inert, which is a confusing way to have no Atmos while every setting
      # that appears to control Atmos reads "true".
      "audiooutput.passthrough" = "true";

      # Atmos rides inside Dolby Digital Plus on streaming sources, so E-AC3
      # is the switch that actually puts Atmos on the soundbar. TrueHD is
      # the rarer disc-era carrier and now works too — it needs 8-channel
      # HBR, which the stereo profile could not offer.
      "audiooutput.ac3passthrough" = "true";
      "audiooutput.eac3passthrough" = "true";
      "audiooutput.truehdpassthrough" = "true";

      # Backstop for sources whose codec cannot be bitstreamed: re-encode to
      # DD 5.1 rather than collapsing to stereo.
      "audiooutput.ac3transcode" = "true";
    };
  };

  # The library itself belongs on the bulk pool, not on zroot: zdata/games
  # already exists for exactly this (see machines/ernst/disko.nix, "future
  # Steam library"), and a mirrored 960 GB system pool is the wrong place for
  # hundreds of GB of games.
  #
  # `L+` forces the symlink each boot, so it is re-established after the
  # rollback regardless of what the persisted .local/share contains.
  # The couch stack (modules/roles/htpc.nix): boots into Kodi on the TV and
  # switches to Steam Big Picture, Bigscreen or the desktop at runtime. ZFS
  # throughout — the gaming arm is the stock nixpkgs gamescope session, not
  # Jovian (see modules/roles/htpc.nix for why that distinction holds).
  clanarchy.roles.htpc = {
    enable = true;
    user = "go";
    # The living room watches more than it plays, so the machine should
    # come up in the media client rather than in Steam. Gaming is one
    # `clanarchy-session-select gamescope` away, and Kodi's own Exit
    # lands there too (see the kodi arm in modules/roles/htpc.nix).
    defaultSession = "kodi";
    # Autologin on: this is a TV appliance and should behave like one —
    # power on, land in the session, no keyboard required.
    #
    # This was previously off, on the reasoning that ernst fronts the NAS
    # array and physical access should meet a login prompt.  That trade
    # is being made deliberately, and it is narrower than it looks: `go`
    # is not in `wheel`, and roles/server.nix sets
    # `security.sudo.execWheelOnly`, so the couch session cannot sudo at
    # all.  The array is reachable from it only as far as the filesystem
    # permissions allow, which is the same exposure a logged-in `go`
    # already had — autologin changes who can *start* that session, not
    # what it can do.
    #
    # What it does mean: anyone with physical access to the living room
    # gets that session.  If ernst ever grows a couch-reachable path to
    # something privileged, revisit this first.
    autologin.enable = true;

    # The TV hangs off the dGPU (Navi 31 / RX 7900 XTX at 0000:03:00.0,
    # card1-HDMI-A-1).  The iGPU at 0000:7a:00.0 stays reserved for the
    # GL.iNet Comet KVM on card2-HDMI-A-2, which is why the GPU is pinned
    # by PCI address rather than left to the compositor's own choice:
    # card numbering is enumeration order (card0 was the iGPU until
    # 2026-12-18, now it is card2) and can flip
    # on a kernel bump, which would put the session on the KVM's head and
    # take the compute card away from ROCm.
    #
    # The same dGPU is the ROCm card (see roles.ollama below), AND THAT
    # IS A CONFLICT.  This comment used to say it was not:
    #
    #   "A session and ROCm workloads share a GPU without trouble —
    #    compute goes through the render node, KMS through the card
    #    node — so this is a note for future readers rather than a
    #    conflict."
    #
    # The sentence is true about DEVICE NODES and irrelevant, because
    # the two do not compete for nodes.  They compete for VRAM, and
    # VRAM is finite in a way the node argument never addressed.
    #
    # MEASURED on ernst 2026-10-09, when it stopped being theoretical:
    # llama-swap loaded a model sized against an IDLE card, the session
    # could no longer pin a framebuffer, and gamescope answered ENOMEM
    # by calling abort() — nine times in eleven minutes, each one
    # relogged in by SDDM, until the model's idle ttl expired and ended
    # it with nobody having intervened.  Kernel, every time:
    #
    #   amdgpu: [drm] *ERROR* Not enough memory for command submission!
    #   [drm:amdgpu_dm_plane_helper_prepare_fb] *ERROR* Failed to pin
    #     framebuffer with error -12
    #
    # What keeps them apart now is TWO things, neither of which is this
    # comment: a VRAM reserve the evaluator enforces (`vram.reserveMiB`
    # under roles.inference) and `gpu.preempt.units` below.  There was a
    # third — a 503 gate on karakeep's leg — and it was REMOVED three
    # days after it landed, because it never saved the bookmark it was
    # meant to save.  See
    # docs/incidents/ernst-card1-vram-starvation-2026-10-09.md and the
    # note on `systemd.services.llama-swap` in local-ai.nix.
    #
    # Naming it here also makes the session wait for the TV to be awake
    # before starting a compositor on that card; a TV that is off reads
    # as `disconnected`, and gamescope answers a card with no connected
    # output by segfaulting.  See modules/roles/htpc.nix.
    display.gpuPciAddress = "0000:03:00.0";
    # The same card, by Vulkan ID, so gamescope draws on it rather than on
    # the iGPU's KVM head. Navi 31 (1002:744c); the iGPU is 1002:13c0.
    display.gpuVkDevice = "1002:744c";

    # Hand the card back at the one moment the session is about to need
    # it.  Not while a session merely exists — this machine autologins
    # into one at boot and holds it all day, so that would mean never
    # running inference at all.
    gpu.preempt.units = ["llama-swap.service"];
    gpu.gamingHold.units = ["llama-swap.service"];

    # Demote rather than relogin a dying session forever.
    #
    # `kodi` first because it is measured cheaper, not because it is
    # preferred: 326 MiB of VRAM against Big Picture's ~1350, so it is
    # the mode most likely to survive whatever just exhausted the card
    # — and it is the one a person on the sofa can drive with a remote.
    # `desktop` (Plasma Bigscreen) after it, as the last rung that still
    # draws something.
    crashLoop = {
      enable = true;
      fallbackChain = ["kodi" "desktop"];
    };

    # The living-room set is an HDR LG, and the couch use case is
    # watching films rather than only playing games: without this the
    # gamescope session is SDR, so Jellyfin's HDR material has to be
    # tone-mapped to SDR on the server — a 4K Dolby Vision transcode
    # that ernst's iGPU manages at barely realtime (0.87x measured
    # 2026-09-04). HDR output is what lets the client direct-play it
    # instead, which costs the server nothing at all.
    display.hdr.enable = true;

    # Phone remote (Kore) for the couch, since the TV remote cannot
    # reach Kodi: no CEC adapter is fitted, and CEC over the GPU's HDMI
    # does not exist on consumer cards.
    #
    # This opens a full control surface — browse, play, shut the machine
    # down — on the box that fronts the array, so it is only half the
    # job: Kodi's own web server must be given a username and password
    # in Services -> Control, which is runtime state this cannot set.
    # Reachability from the phone's VLAN is the UDM-Pro's business, the
    # same as it was for Jellyfin.
    # → clanarchy.desktop.kodi.remoteControl.enable, below.
  };

  # Stylix and the palette (imported in flake.nix) still theme the greeter's
  # cursor; the desktop itself is Plasma Bigscreen, which the role brings.
  imports = [
    ../../modules/roles/htpc.nix
    ../../modules/desktop/greeter.nix
    ../../modules/desktop/gamescope.nix
    ../../modules/desktop/kodi.nix
    ../../modules/wallpapers/hokusai.nix
    # The Immich add-on's API key, held outside Kodi (it leaked into logs).
    ./immich-kodi-proxy.nix
  ];
  clanarchy.theme = "rose-pine";
  # Hokusai in Bigscreen's wallpaper selector.
  clanarchy.wallpapers.hokusai.enable = true;

  # modules/hardware/display.nix is imported for the greeter (flake.nix)
  # and would move this to "auto". ernst's boot console is a server's, and
  # stays exactly as it was.
  boot.loader.systemd-boot.consoleMode = "keep";

  # The greeter and Steam the couch switcher runs (modules/desktop/).
  # The library goes to zdata/games: /srv/games/go, linked to
  # ~/.local/share/Steam. A mirrored 960 GB system pool is the wrong place for
  # hundreds of GB of games, and zdata/games exists for exactly this (see
  # machines/ernst/disko.nix, "future Steam library").
  clanarchy.desktop.kodi.remoteControl.enable = true;

  # A terminal on the TV: foot with the fleet's config (font, keys, Stylix
  # colours — modules/desktop/foot-hm.nix), in place of Konsole. Only the
  # terminal: go's shell stays bash, lgo's own shell setup carries mail
  # credentials and does not belong on the couch account. The size is the
  # TV's, not the one foot-hm derives from clanarchy.display.scale.
  # llama-swap is preempted before every session start (gpu.preempt.units
  # above), so the television waits for it to stop. Its default 90 s stop
  # timeout let a graceful shutdown drain an in-flight request first.
  # MEASURED on ernst 2026-12-23: 30 s ("received signal terminated"
  # 13:41:22 → "shutdown complete" 13:41:52, a /v1/chat/completions in
  # flight), and greetd started only after that. The cut costs one failed
  # request its caller retries; waiting costs a black TV.
  systemd.services.llama-swap.serviceConfig.TimeoutStopSec = "5s";

  home-manager.users.go = {
    imports = [../../modules/desktop/foot-hm.nix];
    home.username = "go";
    home.homeDirectory = "/home/go";
    home.stateVersion = "25.11";
    programs.foot.settings.main.font = lib.mkOverride 40 "MonaspiceAr Nerd Font Mono:size=18";
  };

  clanarchy.desktop.greeter.enable = true;
  # A 4K TV seen from the sofa: at 1.0 the greeter is unreadable from there.
  services.displayManager.noctalia-greeter.settings.output.scale = 2.0;
  clanarchy.desktop.gamescope = {
    enable = true;
    users = ["go"];
    libraryRoot = "/srv/games";
  };

  # Gaming Mode taste, on top of the role's flags (HDR, the TV's GPU):
  #   --mouse-sensitivity 1.5  the pointer was too slow across a 4K TV from
  #                            the sofa (gamescope multiplies mouse motion).
  #   --adaptive-sync          VRR "if available". MEASURED 2026-12-23: the
  #                            LG reports no VRR range on HDMI-A-1 (min 0,
  #                            max 0), so this does nothing until VRR/
  #                            FreeSync is switched on in the TV's own
  #                            settings. Harmless until then.
  programs.steam.gamescopeSession.args = ["--mouse-sensitivity" "1.5" "--adaptive-sync"];
}
