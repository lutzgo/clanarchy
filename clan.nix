{inputs, ...}: {
  clan = {
    # Instantiate pkgs once per system with overlays applied.
    #
    # With clan-core main this instance reaches ONLY `configsPerSystem` — the
    # copies vars generators run in (clan-core's overridePkgs.nix).  The
    # deployed `nixosConfigurations.<name>` never set `nixpkgs.pkgs`, so they
    # get the overlay and config from `nixpkgs.overlays`/`nixpkgs.config` in
    # modules/base.nix and per machine (allowUnfree) instead.  Keep the two
    # in step: whatever this sets, a deployed machine needs from a module.
    # Found 2026-11-04 (#406), when the overlay turned out to apply nowhere.
    pkgsForSystem = system:
      import inputs.nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
          # posthog is marked `broken` upstream and the marker is accurate —
          # one test of 4199 fails.  lib/overlays.nix disables that test; an
          # overlay cannot clear a `meta` marker, so the flag is lifted here.
          # Scoped to the one package, never `allowBroken`: a blanket flag
          # would silently admit the next broken dependency, and open-webui
          # (the consumer) is WAN-exposed.  Drop both when nixpkgs clears it.
          problems.handlers.posthog.broken = "warn";
        };
        overlays = [(import ./lib/overlays.nix)];
      };

    meta.name = "clanarchy";
    meta.domain = "goclan.org";

    # Deploy over ZeroTier (900) first, iroh only as the fallback.  clan-core
    # hardcodes iroh at 3000, above ZeroTier, but dumbpipe's listener exits
    # whenever any one tunnelled connection closes, cutting every other ssh
    # through it: 2026-12-16 a `clan machines update jens` died at exit 255
    # mid-build while short sessions came and went.
    exports."clan-core/p2p-ssh-iroh:iroh::".networking.priority = inputs.nixpkgs.lib.mkForce 500;

    # ── Custom clan service modules ──────────────────────────────────────────
    # Registered here so they can be referenced by module.name in inventory.
    # Other clans can consume these by adding clanarchy as a flake input and
    # referencing module.input = "clanarchy".
    modules."@clanarchy/machine-type" = import ./service-modules/machine-type.nix;
    modules."@clanarchy/software" = import ./service-modules/software.nix;
    modules."@clanarchy/local-ai" = import ./service-modules/local-ai.nix;
    modules."@clanarchy/monitoring" = import ./service-modules/monitoring.nix;
    modules."@clanarchy/yubikey" = import ./service-modules/yubikey.nix;
    modules."@clanarchy/printing" = import ./service-modules/printing.nix;
    modules."@clanarchy/haos" = import ./service-modules/haos.nix;
    modules."@clanarchy/atuin" = import ./service-modules/atuin.nix;

    inventory.machines = {
      miralda = {};
      jens = {};
      biene = {};
      ernst = {};
      birte = {};
      gerald = {}; # CrowPi L, Raspberry Pi 4 (aarch64)
    };

    inventory.instances = {
      # ── Machine archetypes ─────────────────────────────────────────────────
      # Each machine is assigned to a hardware/role archetype. The desktop,
      # the couch stack (ernst, birte) and the users are not roles: they are
      # modules enabled in each machine's configuration.nix.
      machine-type = {
        module.input = "self";
        module.name = "@clanarchy/machine-type";
        roles.laptop.machines.miralda.settings.framework.enable = true;
        roles.laptop.machines.jens.settings.framework.enable = true; # Framework 12
        roles.laptop.machines.biene = {}; # no Framework hardware
        roles.laptop.machines.birte = {}; # Steam Deck OLED — battery-backed handheld
        roles.server.machines.ernst = {};
        roles.rpi.machines.gerald = {}; # CrowPi L; boot loader in machines/gerald
      };

      # ── SSH baseline ────────────────────────────────────────────────────────
      sshd = {
        # Tag-assigned again since 2026-12: clan-cli's inventory allowlist now
        # covers `instances.*.roles.*.tags.*.settings`, which is what forced
        # the hand-written machine list from 2026-11-02 on.
        roles.server.tags.all = {};
        # Trust the clan SSH CA for <machine>.goclan.org (no TOFU by name).
        # ZeroTier IPs are not in the certificate, so
        # modules/networking/clan-known-hosts.nix stays.
        roles.client.tags.all = {};
        roles.server.settings.authorizedKeys = {
          "admin-machine-1" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPo4uZn6hVFTnJ0K7eagj1XL0jVn9t6sSU8RAejhWBy+ clanarchy_admin";
          "lgo-yubikey" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHWqIBqtNcJbK+BruKbXHCR4ktt3wYM3QHAhda0N8HdB openpgp:0x59BAD230";
        };
      };

      # ── Zerotier VPN ────────────────────────────────────────────────────────
      # ernst is the controller; all machines are peers.
      #
      # ernst, not miralda, since 2026-11-23.  ZeroTier's data plane is
      # peer-to-peer, but every member's certificate of membership is issued
      # by the controller, and peers only accept each other's frames while
      # those certificates are recent.  With the controller on a laptop that
      # is often off, jens↔ernst went dark over ZeroTier while both showed
      # `OK` and a DIRECT path; it came back the moment miralda was switched
      # on.  ernst is the one machine that is always on.
      #
      # The network id is derived from the controller's identity, so this
      # change renumbered every ZeroTier address.  Nothing in the repo may
      # hardcode one: read vars/shared/zerotier-ip-<m>-zerotier/ip/value.
      zerotier = {
        roles.controller.machines."ernst" = {};
        # ernst is the controller AND a peer.
        roles.peer.tags.all = {};
        # A deploy rides on this unit (and on iroh below).  If a switch
        # restarts it, the deploy's ssh dies, switch-to-configuration loses
        # its stdout and exits 101 between "stop" and "start" — 2026-12-16 the
        # nixpkgs bump left every ernst container stopped that way.  A changed
        # transport therefore takes effect at the next reboot, not mid-switch.
        roles.peer.extraModules = [{systemd.services.zerotierone.restartIfChanged = false;}];
      };

      # ── Deploy transport: SSH over iroh ────────────────────────────────────
      # sshd reachable through iroh (QUIC, NAT traversal, relays) as well, so
      # `clan machines update`/`clan ssh` work when ZeroTier is down or the
      # machine is behind someone else's NAT. Priority 3000 > ZeroTier's 900,
      # so clan tries it first and falls back to ZeroTier. Experimental
      # upstream. Anyone with a machine's ticket (a public var) can reach its
      # sshd; it accepts keys only (sshd instance above).
      iroh = {
        module.name = "p2p-ssh-iroh";
        roles.server.tags.all = {};
        # Not restarted by a switch; see the zerotier instance above.
        roles.server.extraModules = [{systemd.services."p2p-ssh-iroh-iroh".restartIfChanged = false;}];
      };

      # ── Shell history: Atuin, synced through ernst ─────────────────────────
      # Server on ernst's ZeroTier address; lgo's laptops as clients sharing
      # one key. service-modules/atuin.md has the first-use steps.
      atuin = {
        module.input = "self";
        module.name = "@clanarchy/atuin";
        roles.server.machines.ernst = {}; # registration off: lgo is registered
        roles.client.machines.miralda = {};
        roles.client.machines.jens = {};
        roles.client.machines.gerald = {};
      };

      # ── YubiKey ────────────────────────────────────────────────────────────
      yubikey = {
        module.input = "self";
        module.name = "@clanarchy/yubikey";
        roles.default.machines.miralda = {};
        # The key travels with lgo, so every machine lgo logs into needs the
        # pcscd + pinentry-qt wiring — not just the one it was first set up on.
        roles.default.machines.jens = {};
        roles.default.machines.gerald = {};
      };

      # ── Printing ───────────────────────────────────────────────────────────
      printing = {
        module.input = "self";
        module.name = "@clanarchy/printing";
        roles.default.machines.miralda = {};
        roles.default.machines.jens = {};
      };

      # ── Home Assistant OS, in a VM ─────────────────────────────────────────
      #
      # Replaces the `hass` nspawn container (M24): HAOS brings the Supervisor
      # and the add-on store, which Core-on-NixOS cannot.  Everything below is
      # the VM's SHELL; what runs inside is HAOS's.  See
      # service-modules/haos.md.
      haos = {
        module.input = "self";
        module.name = "@clanarchy/haos";
        roles.host.machines.ernst.settings = {
          # The instance keeps the container's name, so every log line,
          # dashboard label and runbook that says `hass` still means it.
          name = "hass";

          # Sized for add-ons, not for Core alone — Music Assistant among
          # them (measured as a container: ~230 MiB, near-idle CPU).  4 of the
          # 9950X's 16 cores, 8 GiB in hugepages.
          vcpus = 4;
          memoryMiB = 8192;
          hugepages = true;

          disk = {
            zvol = "zdata/vm/hass";
            sizeGiB = 64;
          };
          stateDir = "/srv/state/haos-hass";

          # PCI order is interface order inside HAOS — append, never insert.
          nics = [
            # VLAN 90, Services.  The container's MAC and 10.0.90.27, so
            # Traefik, the service index and Music Assistant need no change.
            # Asserted against machines/ernst/allocations.nix.  Since
            # 2026-11-05 the guest sets 10.0.90.27 STATICALLY here, with no
            # gateway: DHCP would bring the reservation's default route, and
            # the default route decides which leg the Matter and Thread apps
            # use (see iot0 below).  The UDM-Pro reservation stays, so that
            # nothing else is ever leased the address.
            {
              tap = "hass0";
              kind = "bridged";
              vlan = 90;
              mac = "02:00:00:90:00:13";
              # 8123.  Under HAOS the Supervisor pins Core to 8123 and ignores
              # `http.server_port`.  Port 80 is only the FIRST-BOOT onboarding
              # server (before Core is set up), which redirects 8123 -> 80 and
              # misled the second deploy of 2026-11-05 into pointing everything
              # at 80.  Measured after the state migration: 80 refused, 8123
              # answers 200 with Traefik's headers.
              allowFrom = [
                {
                  peer = "10.0.90.12";
                  port = 8123;
                } # Traefik: the web UI and the companion app
                {
                  peer = "10.0.90.13";
                  port = 8123;
                } # the service index's widget
                {
                  peer = "10.0.90.14";
                  port = 8123;
                } # Prometheus: /api/prometheus, with a bearer token
                # The Music Assistant app (host networking, so the guest's own
                # 8095): `music.goclan.org`, and the service index's up/down probe.
                {
                  peer = "10.0.90.12";
                  port = 8095;
                }
                {
                  peer = "10.0.90.13";
                  port = 8095;
                }
              ];
            }
            # VLAN 20, IoT — ON the segment it discovers, so mDNS and SSDP
            # never cross a boundary.  Same MAC as the container's iot0.
            #
            # And the guest's PRIMARY leg since 2026-11-05: the default route
            # and IPv6 are here, not on hass0.  The Matter Server and
            # OpenThread Border Router apps both take the Supervisor's primary
            # interface as their own, and Matter is IPv6 on the devices' own
            # link: Wi-Fi Matter devices are on VLAN 20, and phones join
            # skynet-iot to pair.  OTBR sends its router advertisements (an
            # on-link ULA prefix, and the route to the Thread mesh) here, so a
            # phone on VLAN 20 reaches a Thread device through the guest.  The
            # guest-side settings are in service-modules/haos.md ("Guest network settings").
            {
              tap = "iot0";
              kind = "bridged";
              vlan = 20;
              mac = "02:00:00:20:00:01";
              allowFrom = [
                {
                  proto = "udp";
                  port = 5353;
                } # mDNS, both families
                {
                  proto = "udp";
                  port = 1900;
                } # SSDP
                {
                  proto = "icmpv6";
                  port = null;
                } # neighbour discovery, router solicitations from phones, MLD
                {
                  proto = "udp";
                  port = 5540;
                } # Matter: the controller's port, and phone -> Thread device
                #   through the guest's routing (OTBR's border routing)

                # The Music Assistant app's two MusicCast speakers, by address.
                # 8097 is MA's stream server, which the SPEAKER fetches.  The UDP
                # range is aiomusiccast's event socket: an ephemeral port the
                # receiver pushes status to — without it playback works and the
                # UI never updates.  32768:60999 is the Linux default
                # ip_local_port_range; confirm it inside HAOS.
                {
                  peer = "10.0.20.31";
                  port = 8097;
                } # Küche
                {
                  peer = "10.0.20.31";
                  proto = "udp";
                  port = "32768:60999";
                }
                {
                  peer = "10.0.20.32";
                  port = 8097;
                } # Renate
                {
                  peer = "10.0.20.32";
                  proto = "udp";
                  port = "32768:60999";
                }
              ];
            }
            # ai3: the conversation agent, STT and TTS (local-ai exposeOn).
            {
              tap = "ai3";
              kind = "p2p";
              mac = "02:00:00:fe:93:02";
              hostAddress6 = "fdca:fe93::1";
              guestAddress6 = "fdca:fe93::2";
            }
            # kodi0: Kodi on the host, which binds the wildcard.
            {
              tap = "kodi0";
              kind = "p2p";
              mac = "02:00:00:fe:96:02";
              hostAddress6 = "fdca:fe96::1";
              guestAddress6 = "fdca:fe96::2";
            }
          ];

          usb = [
            # Two Nabu Casa ZBT-2s, SAME vendor and product — the serial is
            # the only thing that tells them apart.
            {
              name = "zigbee";
              vendorId = "303a";
              productId = "831a";
              serial = "1CDBD45E613C";
            }
            {
              name = "thread";
              vendorId = "303a";
              productId = "831a";
              serial = "DCB4D90E9BD0";
            }
            # The OLDER of the host's two Bluetooth dongles: a CSR8510 A10
            # (Bluetooth 4.0, full-speed USB).  The host keeps the TP-Link
            # UB500 (2357:0604, Bluetooth 5).  It reports NO serial, and CSR
            # clones commonly share 0a12:0001, so it is pinned to its physical
            # socket instead: behind the USB hub on 1-4 (a second hub inside
            # it at 1-4.4), measured 2026-12-03 as kernel port 1-4.4.2.  Moving
            # it to ANY other socket, including another hub socket, is a config
            # change here — otherwise haos-hass fails to start (0 matches).
            {
              name = "bluetooth";
              vendorId = "0a12";
              productId = "0001";
              port = "1-4.4.2";
            }
          ];

          # The `haos-hass-metrics` generator PROMPTS for a long-lived access
          # token (HA: Profile → Security), and a pending prompt blocks every
          # deploy.  So the token is created and `clan vars generate ernst` is
          # run BEFORE this change lands.  Its scrape is the `homeassistant`
          # job in @clanarchy/monitoring, and it needs `prometheus:` in the
          # guest's configuration.yaml.
          metrics.enable = true;
        };
      };

      # ── Syncthing: two separate clusters, not one ──────────────────────────
      # clan's syncthing service puts every peer of an instance in every other
      # peer's device list; pairs that share no folder then connect and drop every
      # ~10 s, forever, burying real faults in the journal. Separate instances keep
      # the device lists disjoint, and make instance membership the sharing scope
      # (`devices = [ ]` = everyone in THIS instance): to share with a machine, put
      # it in the instance. openDefaultPorts opens the ZeroTier interfaces only.
      # `clan vars generate <machine>` once per new peer.

      # The laptops: lgo's and Sabine's ~/Public.
      syncthing-home = {
        module = {
          name = "syncthing";
          input = "clan-core";
        };
        roles.peer.machines.miralda.settings = {
          openDefaultPorts = true;
          folders.public.path = "/home/lgo/Public";
        };
        roles.peer.machines.jens.settings = {
          openDefaultPorts = true;
          folders.public.path = "/home/lgo/Public";
        };
        roles.peer.machines.biene.settings = {
          openDefaultPorts = true;
          folders.public.path = "/home/sabine/Public";
        };
      };

      # ── The ROM library: ernst masters it, birte plays it offline ──────────
      # ernst's copy is authoritative (RomM scans it; zdata/roms is snapshotted,
      # because Syncthing replicates deletions, it is not a backup). birte's full
      # copy is what works away from home (machines/ernst/containers/romm.nix).
      # Two folders, `roms` and `bios`, not one root: RetroDECK's directory also
      # holds saves, states and scraped media, which must not land on ernst.
      # ignorePerms: Syncthing owns neither end (RomM's 2770 root:romm, the Deck's
      # deck:roms), so chmod fails, and each machine's own setgid layout must win.
      syncthing-roms = {
        module = {
          name = "syncthing";
          input = "clan-core";
        };
        roles.peer.machines.ernst.settings = {
          openDefaultPorts = true;
          folders.roms = {
            path = "/srv/roms/roms";
            ignorePerms = true;
          };
          folders.bios = {
            path = "/srv/roms/bios";
            ignorePerms = true;
          };
        };
        roles.peer.machines.birte.settings = {
          openDefaultPorts = true;
          folders.roms = {
            path = "/games/retrodeck/roms";
            ignorePerms = true;
          };
          folders.bios = {
            path = "/games/retrodeck/bios";
            ignorePerms = true;
          };
        };
      };

      # ── The darktable raw archive: ernst holds all of it, the laptops work on it ─
      # One directory per film roll: ARWs plus their XMP sidecars, which ARE the
      # edits — run_crawler_on_start (modules/users/lgo/darktable.nix) makes each
      # laptop pick up the other's. library.db/data.db are NOT here and never
      # synced. zdata/darktable is snapshotted because a deletion anywhere
      # (including darktable's "delete" on a laptop) propagates everywhere.
      # A laptop that should not hold every roll ignores some: see
      # machines/jens/configuration.nix and docs/guides/darktable-sync.md.
      # ignorePerms: ernst's tree is syncthing's, the laptops' is lgo's.
      syncthing-darktable = {
        module = {
          name = "syncthing";
          input = "clan-core";
        };
        roles.peer.machines.ernst.settings = {
          openDefaultPorts = true;
          folders.darktable = {
            path = "/srv/darktable";
            ignorePerms = true;
          };
        };
        roles.peer.machines.miralda.settings = {
          openDefaultPorts = true;
          folders.darktable = {
            path = "/home/lgo/Pictures/Darktable";
            ignorePerms = true;
          };
        };
        roles.peer.machines.jens.settings = {
          openDefaultPorts = true;
          folders.darktable = {
            path = "/home/lgo/Pictures/Darktable";
            ignorePerms = true;
          };
        };
      };

      # ── Wi-Fi ───────────────────────────────────────────────────────────────
      # Official clan wifi service — replaces the bespoke modules/wifi.nix and
      # the wifi-home vars generator.  The SSID and PSK are prompted at
      # `clan vars generate <machine>` time (shared across machines via share = true).
      wifi = {
        roles.default.machines.miralda = {};
        roles.default.machines.jens = {};
        roles.default.machines.biene = {};
        roles.default.machines.birte = {}; # Steam Deck — wifi only
        roles.default.machines.gerald = {}; # CrowPi L — wifi until a cable is run
        # ernst is wired-only — intentionally excluded.
        roles.default.settings.networks = {
          home = {}; # prompts: SSID "skynet", PSK; keyMgmt defaults to wpa-psk
        };
      };

      # ── Local AI: llama.cpp inference, voice, vision, image (M19) ─────────
      #
      # OLLAMA IS GONE FROM ernst.  It was replaced by llama-swap in front of
      # llama-server in router mode, and the replacement was measured before it
      # was taken — see M19 (docs/history.md) and
      # ~/.local/share/m19-llamacpp/PHASE0-NOTES.md.  The decisive result is
      # that context overflow stops being silent: ollama answers an over-long
      # prompt with HTTP 200, a truncated head and a fabricated answer, where
      # llama-server answers HTTP 400 naming both numbers.  That is standing
      # note SN1's core hazard removed at the mechanism.
      #
      # MIRALDA STILL RUNS ITS OWN OLLAMA and is deliberately out of scope: its
      # gfx1103 iGPU is a different problem with a different answer, and
      # migrating it is not this milestone's business.  It keeps
      # `roles.ollama`, which is why that role still exists in the module.
      local-ai = {
        module.input = "self";
        module.name = "@clanarchy/local-ai";

        # ── ernst: the inference server ──────────────────────────────────
        #
        # RX 7900 XTX (gfx1100) is natively supported by ROCm, so there is NO
        # HSA override — forcing one selects the wrong kernels for a card that
        # already has correct ones.  The card is shared with the HTPC gaming
        # session rather than passed through to a VM: VFIO would bind it to
        # vfio-pci and take it away from the host (invariant #5), making
        # inference and gaming mutually exclusive.  Sharing means they merely
        # compete for VRAM, which is a far better failure mode — and since M19
        # that competition is arbitrated rather than hoped about.
        roles.inference.machines.ernst.settings = {
          # Accept the SSH forward jens uses (see roles.opencode.machines.jens).
          # llama-swap stays bound to loopback — this authorises one key
          # restricted to forwarding 127.0.0.1:11434 and nothing else.  The
          # port is unchanged from the ollama era ON PURPOSE, so jens's
          # `permitopen` restriction needs no edit at all.
          remoteClients.enable = true;

          # ── THE CARD IS SHARED WITH THE TELEVISION ─────────────────────
          #
          # The compositor on 0000:03:00.0 is a claimant llama-swap's
          # `exclusive` group cannot see and cannot evict: it is not one of
          # llama-swap's children, so when a model takes the last of the
          # VRAM the session does not get swapped out, it ABORTS.  See the
          # roles.htpc block above for what that looked like on 2026-10-09.
          #
          # These three numbers are what stop it happening again, and only
          # the first two are judgement — the third is read off the card.
          vram = {
            # MEASURED: /sys/class/drm/card1/device/mem_info_vram_total
            # reports 25753026560 bytes.  Note it is NOT 24576 — the usable
            # figure is below the nominal 24 GB and the difference is larger
            # than some of the margins being argued about here.
            totalMiB = 24560;

            # MEASURED on ernst 2026-10-09, summing amdgpu_gem_info per
            # process with each session idle and nothing else on the card:
            #
            #   Kodi (kodi.bin --standalone --windowing=gbm)     326 MiB
            #   Steam Big Picture                             ~1350 MiB
            #     gamescope-wl 225 + Xwayland 276 + steamwebhelper 604
            #     + steamwebhelper 215 + steam 31
            #
            # 1600 is the larger of the two plus 250 MiB, which covers the
            # framebuffer pin during a modeset and steamwebhelper's growth
            # over an evening.
            #
            # THIS IS A FLOOR, NOT A SAFETY MARGIN, and it is the lever that
            # will look cheapest the next time a model does not fit.  The
            # 460 MiB that used to sit here was not chosen either — it was
            # whatever happened to be left over, and that is exactly how the
            # television ended up crash-looping.
            reserveMiB = 1600;
          };

          # ── The two containers that need llama-swap ────────────────────
          #
          # llama-swap binds 127.0.0.1 and stays there, so each consumer gets
          # its own point-to-point ULA veth, a proxy on the host end, and one
          # firewall accept for the container end.  Nothing on any VLAN.
          #
          # BOTH ENTRIES ARE REQUIRED AND THE SECOND WAS MISSED ONCE.
          # `monitoring` had a bespoke option and worked; `webui` was pointed at
          # fdca:fe91::1 with nothing listening, so Open WebUI showed "No models
          # available" and voice input span forever — three layers from the
          # cause.  One list now, so a consumer cannot be half-added.
          #
          # These are also where M19 widens ernst's attack surface, and the
          # interim-rule ledger says so: two extra listeners, each on a /128
          # whose only peer is one container.
          exposeOn = [
            # M6's mon0. Prometheus scrapes llama-swap's /metrics here — the
            # target M13 declined to add because ollama served none.
            {
              name = "monitoring";
              address = "fdca:fe90::1";
              allowedSource = "fdca:fe90::2";
            }
            # ai1, one /64 along so the two links cannot be confused in a
            # routing table. Carries Open WebUI's chat AND its STT.
            #
            # THIS ENTRY WAS CORRECT AND THE LEG WAS NOT.  From M27's deploy on
            # 2026-09-19 until M29 measured it on 2026-09-24, the Open WebUI
            # container had no second interface at all: karakeep below asked for
            # the same veth NAME (`ai0`), the name is host-global, and only one
            # container can hold it.  Nothing reported it — the host end binds
            # whether or not the address exists anywhere, so every indicator
            # here and on the host said healthy.  The legs are now named for
            # their ULA and machines/ernst/networking.nix asserts uniqueness.
            {
              name = "webui";
              address = "fdca:fe91::1";
              allowedSource = "fdca:fe91::2";
            }
            # M27's karakeep container, one /64 further along again.  Auto-
            # tagging and summarisation of every saved page.
            #
            # IT COSTS NO VRAM, which is why it is a third consumer rather than
            # an argument about the budget: containers/karakeep.nix names
            # `qwen3-coder-30b` as its text model — the one llama-swap already
            # holds resident for the coding agent — so nothing is evicted and
            # nothing is loaded twice.  Naming any other text model there would
            # turn every bookmark into an eviction and stall the agent.
            {
              name = "karakeep";
              address = "fdca:fe92::1";
              allowedSource = "fdca:fe92::2";
            }
            # The Hermes agent's container.
            {
              name = "hermes";
              address = "fdca:fe97::1";
              allowedSource = "fdca:fe97::2";
            }
            # sgo's Hermes container.
            {
              name = "hermes-sgo";
              address = "fdca:fe9b::1";
              allowedSource = "fdca:fe9b::2";
            }
            # The family's Hermes container.
            {
              name = "hermes-go";
              address = "fdca:fe9c::1";
              allowedSource = "fdca:fe9c::2";
            }
            # Nextcloud Assistant (integration_openai), over the container's existing dav0 leg —
            # the same /64 mneme uses the other way round for CalDAV. It names the resident
            # model and whisper only, so it evicts nothing (containers/nextcloud.nix).
            {
              name = "nextcloud";
              address = "fdca:fe99::1";
              allowedSource = "fdca:fe99::2";
            }
            # Paperless's "Apply AI suggestions" workflow, over the container's existing doc0
            # leg — the /64 mneme uses the other way round to read the archive. Same resident
            # model, so it evicts nothing (containers/paperless.nix, "THE ARCHIVE SORTS ITSELF").
            {
              name = "paperless";
              address = "fdca:fe95::1";
              allowedSource = "fdca:fe95::2";
            }
          ];
        };

        # ── ernst: the model set ────────────────────────────────────────
        #
        # ONE ATTRSET, TWO CONSUMERS — the fetcher and llama-server's preset
        # INI are both rendered from this, so a model cannot be downloaded but
        # undeclared, or declared but never fetched.  That is the structural
        # answer to the ollama era's two failures: a registry tag that never
        # existed, and a context window that moved when the tag was edited.
        #
        # EVERY url AND hash BELOW WAS FETCHED AND VERIFIED before it was
        # written down, on 2026-09-09.  Do not add an entry any other way.
        roles.models.machines.ernst.settings.models = {
          # The coder model.  Same family and quantisation class as the ollama
          # blob it replaces, so M11's and M19's numbers still describe it.
          # ── KEPT AS A FALLBACK BY M29c, NAMED BY NOTHING ────────────────
          #
          # Every consumer moved to qwen3.6-35b-a3b on 2026-09-25.  This entry
          # stays anyway, for one milestone, because the switch is measured but
          # not yet LIVED WITH: the bake-off says 20/20 tool calls and -7.4%
          # decode, and neither of those is the same as a fortnight of real
          # household questions and real coding sessions.
          #
          # It costs disk and nothing else.  The weights are already fetched,
          # the GPU group is exclusive so an unnamed model is never loaded, and
          # rolling back is one string in three places rather than a 17 GiB
          # download during whatever went wrong.
          #
          # DELETE IT once the new model has earned it — and delete the weights
          # with it (`rm /srv/state/local-ai/models/Qwen3-Coder-30B*`), because
          # the fetcher only adds.
          qwen3-coder-30b = {
            url = "https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF/resolve/main/Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL.gguf";
            hash = "sha256-KEGqMU2RZDSGDPuJkDR1KNzf5cNQ28udFGHb7oj/JTM=";
            filename = "Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL.gguf";
            description = "Qwen3 Coder 30B (A3B, UD-Q4_K_XL)";

            # SN1 LIVES HERE NOW, and that is the point of the placement: the
            # window sits on the model, is required, and moves only when
            # somebody edits this line.  Under ollama it was derived from the
            # tag and set by one global env var, so editing which model was
            # served silently changed the context for every client.
            #
            # 32768 measured: 21799 MiB resident of 24560, f16, 107.5 tok/s.
            contextLength = 32768;

            # f16, REVERSING ernst's ollama-era q8_0 — and the reversal is a
            # measurement, not a preference.  q8_0 existed only because f16 at
            # 65536 spilled on ollama.  On llama.cpp f16 at 32768 fits with
            # 2761 MiB to spare and q8_0 would cost 14.7% of decode (94.6 vs
            # 107.5 tok/s, interleaved, n=5) to buy nothing at this window.
            kvCacheType = "f16";

            # 21799 + 1600 = 23399, under the 24560 ceiling, so this one
            # needs no offload: it was always the smaller of the two and the
            # reserve never squeezed it.  Declared anyway, because the check
            # is per-model — the group is exclusive, so whichever member is
            # resident is the one that has to fit, and a model left
            # unmeasured is exempt by omission rather than by argument.
            residentVramMiB = 21799;
          };

          # The resident model since M29c (2026-09-25); every consumer names it.
          # Chosen by measurement on ernst against the coder model: 99 vs 107 tok/s,
          # 20/20 tool calls each, and multimodal (its own mmproj), which retired the
          # separate vision model. It only fits next to the TV's VRAM reserve with two
          # expert layers in system RAM (`--n-cpu-moe 2`, below): 81.5 tok/s.
          # Before editing:
          #   * contextLength stays 32768: more KV does not fit.
          #   * If it spills, raise --n-cpu-moe (3: ~76 tok/s) before trying
          #     UD-Q3_K_XL (sha256-qDK5aJkl8b0zW76YXN+wbDa/LPJo9Pj27Or6POtRVhc=),
          #     where nested tool-call JSON degrades first: a measurement, not a swap.
          #   * vram.reserveMiB is not a lever; it is where the television lives.
          # Hashes are HuggingFace's LFS oids (nix hash convert). The name is quoted:
          # unquoted, `qwen3.6-35b-a3b` is a dotted path, qwen3."6-35b-a3b".
          # Background: service-modules/local-ai.md and the 2026-10-09 incident.
          "qwen3.6-35b-a3b" = {
            url = "https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
            hash = "sha256-cHpVqKQ5fs3kTeDEmdPmjBrR0kDR2mWCa0lJ0QQ/RFA=";
            filename = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
            description = "Qwen3.6 35B-A3B (UD-Q4_K_XL) — M29c candidate";

            # 32768 TO MATCH THE INCUMBENT, deliberately, so the bake-off
            # compares like with like.  Raising it was once "the first thing
            # to try after the comparison"; it is not, any more — see the
            # measured table above, this model needs two expert layers
            # offloaded just to fit the window it already has.
            contextLength = 32768;
            kvCacheType = "f16";

            # MEASURED on ernst, the HIGHEST reading (2026-10-12, under a live
            # karakeep run): a load-time figure is a floor, the KV cache grows ~200 MiB
            # with use. 22879 + 1600 reserve = 24479 of 24560: 81 MiB spare, so the next
            # change should buy margin back (`--n-cpu-moe 3`). Re-measure UNDER LOAD
            # whenever contextLength, kvCacheType, the quantisation or extraArgs change.
            residentVramMiB = 22879;

            # WHAT MAKES IT FIT.  Two layers' worth of expert tensors live
            # in system RAM instead of VRAM: 1027 MiB saved for 13.8% of
            # decode (94.5 -> 81.5 tok/s).  Attention and the KV cache stay
            # on the GPU, which is why the trade is that cheap on an MoE
            # with ~3B active parameters.
            #
            # Without this the model is 23699 MiB and the reserve cannot be
            # honoured — which is not an abstract overrun: it is the
            # television crash-looping, measured, on 2026-10-09.
            extraArgs = ["--n-cpu-moe 2"];

            # `mmproj-F16.gguf` IS A GENERIC NAME IN A FLAT STORE, and that is
            # recorded rather than worked around.  The other vision entry uses
            # upstream's long form (mmproj-Qwen2.5-VL-7B-Instruct-f16.gguf), so
            # there is no collision today; a future model shipping this same
            # bare name would land on the same path.  That fails LOUDLY — the
            # fetcher verifies each file's hash, so the second declaration
            # cannot quietly overwrite the first — but the fix, if it happens,
            # is `subdir` on both entries rather than a rename here.
            mmproj = "mmproj-F16.gguf";
            extraFiles."mmproj-F16.gguf" = {
              url = "https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/mmproj-F16.gguf";
              hash = "sha256-iXHuTzMf8KTGCTdPMphLPU5twIbAqjXx1jf60YKeiH8=";
            };
          };

          # QWEN4-35B-A3B WAS MEASURED AND NOT TAKEN (2026-12-24, by hand on ernst, TV session up,
          # scripts/ai-bench.py --needle-tokens 50000 plus a three-round variant of its battery):
          #
          #   qwen3.6 here (Q4_K_XL, cpu-moe 3)        91.4 tok/s  20/20  60/60 first call  peak 22283 MiB
          #   qwen4 UD-IQ4_XS, engram on CPU, cpu-moe 0  74.3 tok/s  17/20                    peak 21925 MiB
          #   same + MTP (--spec-type draft-mtp)        89.8 tok/s  17/20  54/60 first call  over budget
          #   same + MTP, cpu-moe 2                     78.4 tok/s  18/20                    peak 22450 MiB
          #
          # Peaks are the model's share (TV's 341 MiB taken off). Qwen4 looks before it acts (searches
          # the mailbox before drafting, reads a light's state before switching it): 59/60 within three
          # rounds, so not wrong, but a round slower on exactly the voice and Paperless requests that
          # must be one call. Worth a re-run when llama.cpp's Qwen4 support matures or a model-watch
          # notice brings a better fit. Weights: /srv/state/local-ai/trial-qwen4 (not declared).
          #
          # The resident weights at 64K, the window Hermes needs. Same GGUF and mmproj.
          # q8_0 halves the KV cache; --n-cpu-moe 3 pays for the rest.
          "qwen3.6-35b-a3b-64k" = {
            url = "https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
            hash = "sha256-cHpVqKQ5fs3kTeDEmdPmjBrR0kDR2mWCa0lJ0QQ/RFA=";
            filename = "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
            description = "Qwen3.6 35B-A3B (UD-Q4_K_XL), 64K q8_0";
            contextLength = 65536;
            kvCacheType = "q8_0";
            extraArgs = ["--n-cpu-moe 3"];
            # Peak under scripts/ai-bench.py (55K-token prompt), display-manager stopped.
            residentVramMiB = 22351;
            mmproj = "mmproj-F16.gguf";
            extraFiles."mmproj-F16.gguf" = {
              url = "https://huggingface.co/unsloth/Qwen3.6-35B-A3B-GGUF/resolve/main/mmproj-F16.gguf";
              hash = "sha256-iXHuTzMf8KTGCTdPMphLPU5twIbAqjXx1jf60YKeiH8=";
            };
          };

          # THE VISION MODEL USED TO BE HERE (`qwen2.5-vl-7b`), AND M29c
          # DELETED IT.  The model above is multimodal, so the eviction it
          # caused is gone rather than mitigated: one resident model answers
          # text and images, karakeep names it in both slots, and there is no
          # second model to swap to.  Verified before deleting — a two-colour
          # test image through `--mmproj` on ernst, 2026-09-25, read correctly
          # including a region the prompt had not mentioned.
          #
          # Its ~5.7 GiB of weights stay on disk until somebody removes them;
          # the fetcher only adds.  `rm /srv/state/local-ai/models/Qwen2.5-VL*`
          # reclaims it and nothing here refers to them any more.

          # Whisper's weights.  Declared here rather than in roles.speech so
          # there is ONE fetcher and one hash-verified store for everything the
          # GPU tier loads — the speech role names the filename and nothing
          # else.  It is not a GGUF and llama-server never loads it; the
          # inference role skips non-LLM entries when rendering the preset INI.
          whisper-large-v3-turbo = {
            url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin";
            hash = "sha256-OUIhcJzVrR9AxG5gMcphvOiJMebgiMGIKUxtWlX/p+I=";
            filename = "ggml-large-v3-turbo-q5_0.bin";
            description = "Whisper large-v3-turbo (q5_0)";
            # Unused for this entry — whisper-server takes neither — but the
            # option is required, deliberately, so that no model can be
            # declared without someone stating its window.
            contextLength = 1;
            kvCacheType = "f16";
            servedByLlama = false;
          };

          # SDXL base 1.0 for ComfyUI, in the same hash-verified store
          # (`servedByLlama = false`: llama-server cannot load it). `subdir` is the
          # ComfyUI category; without it ComfyUI would offer whisper's .bin as a
          # checkpoint. Not Flux: Flux.1-dev is gated on HuggingFace, and a 17 GiB
          # checkpoint leaves no room after the LLM is evicted. Hash verified twice
          # (prefetch and HuggingFace's LFS oid, 2026-09-09).
          sdxl-base-1_0 = {
            url = "https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0/resolve/main/sd_xl_base_1.0.safetensors";
            hash = "sha256-MeNcgPxIKdFPkBU/THTNWckLd59q/gWnTNYSC4k/fls=";
            filename = "sd_xl_base_1.0.safetensors";
            subdir = "checkpoints";
            description = "Stable Diffusion XL base 1.0";
            # Neither applies to a diffusion model; both are required options,
            # deliberately, so that nothing can be declared without a stated
            # window.  Same non-answer the whisper entry gives.
            contextLength = 1;
            kvCacheType = "f16";
            servedByLlama = false;
          };
        };

        # ── ernst: voice ────────────────────────────────────────────────
        #
        # whisper.cpp, NOT Speaches.  Speaches is not in nixpkgs at all, and
        # its STT path runs through CTranslate2, whose GPU backend is CUDA — on
        # a 7900 XTX that is a CPU path with extra steps.  pkgs.whisper-cpp
        # builds with rocmSupport for gfx1100 out of the flake's own nixpkgs,
        # and whisper-server takes --inference-path, so it is OpenAI-shaped
        # with no wrapper and no new flake input.
        roles.speech.machines.ernst.settings = {
          model = "ggml-large-v3-turbo-q5_0.bin";
          # "auto" rather than "de": this household dictates German prose with
          # English package names in it, and pinning the language gets the
          # second half wrong.
          language = "auto";
        };

        # ── ernst: the household agent (M29) ────────────────────────────
        #
        # mneme sits between Home Assistant and llama-swap.  It exists because
        # Home Assistant 2026.5.4 cannot be pointed at a local model: the
        # native `llama_cpp` integration arrived in 2026.8, and this release's
        # `openai_conversation` has no base-URL option at all.  Its `ollama`
        # integration CAN be pointed anywhere and is fully wired to the Assist
        # LLM API, so mneme presents that protocol and translates.  The whole
        # argument, and the three alternatives that were rejected, are in
        # service-modules/local-ai.nix's roles.agent header.
        #
        # IT TAKES NOTHING FROM THE REGISTRIES.  Host service, loopback
        # upstream, one point-to-point peer: no MAC, no address, no uid, no
        # hostname, no Traefik router, no ledger row.  Sequence 16 /
        # 10.0.90.30 / uid 3039 all stay free, and machines/ernst/networking.nix
        # says so where someone allocating the next number will read it.
        roles.agent.machines.ernst.settings = {
          # THE RESIDENT MODEL, for the reason karakeep names it too: the GPU
          # group is exclusive, so any other text model would evict the coder
          # model every time somebody speaks to the house — 21 GiB off zdata,
          # each way, per utterance.  This costs nothing and loads nothing.
          #
          # M29c ANSWERED THAT QUESTION AND THIS IS THE ANSWER.  Measured on
          # ernst 2026-09-25, interleaved n=3 against the incumbent:
          #
          #   qwen3-coder-30b   107.1 tok/s   20959 MiB   20/20 tool calls
          #   qwen3.6-35b-a3b    99.2 tok/s   24100 MiB   20/20 tool calls
          #
          # -7.4% decode for a model two generations newer that also has a
          # vision tower.  It is still an MoE with ~3B active, which is why the
          # speed holds — the dense 27B sibling would have cost roughly 3x.
          model = "qwen3.6-35b-a3b-64k";
          mcp.enable = true;

          # SearXNG over a point-to-point leg rather than its VLAN-90 address.
          # The host's route to 10.0.90.24 is `via 10.0.50.1` (measured), so
          # the VLAN path would send every search out through the UDM-Pro and
          # back; this keeps it inside the machine, which is M6's mon0 argument
          # exactly.  The container end of the leg is the URL.
          webSearch.enable = true;
          webSearch.url = "http://[fdca:fe94::2]:8888";

          # ── AND THIS ONE COSTS SOMETHING, EVERY TIME ────────────────────
          #
          # ComfyUI is in llama-swap's exclusive GPU group, so a picture EVICTS
          # the resident 21 GiB coder model and the next request reloads it —
          # about 15 s each way, stalling the household agent and lgo's coding
          # agent together.  That is the same eviction containers/karakeep.nix
          # accepts for image bookmarks and prices out loud; this is the second
          # place it is paid, and it is enabled deliberately rather than
          # because it was available.
          #
          # The tool's own description tells the model it is expensive, which
          # is the only thing that stops a model treating it as free.
          imageGen.enable = true;
          imageGen.url = "http://127.0.0.1:11434/upstream/comfyui";
          # Served at ha.goclan.org/local/mneme by the Traefik container, from
          # a read-only bind of this directory — the URL Home Assistant used
          # to serve it at, kept so every picture already handed out still
          # resolves.  The hub's /config/www is inside the HAOS guest now,
          # where the host cannot write.  See containers/traefik.nix.
          imageGen.outputDir = "/srv/state/mneme-images";
          imageGen.publicBase = "https://ha.goclan.org/local/mneme";
          # Must name a roles.models entry with subdir = "checkpoints".
          imageGen.checkpoint = "sd_xl_base_1.0.safetensors";
          # Every principal writes pictures there, so the directory belongs to a group.
          imageGen.gid = 3054;

          # lgo: the original instance. Unit, user, uid, wiki and vars keep the names they had; the
          # port moved to 11436 when voice went to the family agent (`go` below), so lgo's mail,
          # ledger and calendar are no longer reachable by whoever speaks to the house.
          principals.lgo = {
            id = "mneme";
            uid = 3039;
            port = 11436;

            exposeOn = [
              # Hermes reaches mneme's tools (/mcp) over its own leg.
              {
                name = "hermes";
                address = "fdca:fe97::1";
                allowedSource = "fdca:fe97::2";
              }
            ];
            # Household ledger for Hermes (read, record); the token stays with mneme.
            finance = {
              url = "http://[fdca:fe9a::2]";
              hostHeader = "finance.goclan.org";
            };
            # Calendar and task tools for Hermes; the app password stays with mneme.
            calendar = {
              url = "http://[fdca:fe99::2]/remote.php/dav/";
              hostHeader = "cloud.goclan.org";
              user = "lgo";
              # lgo's Nextcloud notes (append, never edit) and files (read-only text) for Hermes.
              notesAndFiles = true;
              collective = "GoFamily";
            };
            # Mail tools for Hermes: the password stays with mneme on the host.
            mail = {
              host = "fdca:fe98::2";
              tlsName = "mail.goclan.org";
              user = "lutz@goclan.org";
              senderName = "Lutz Go";
              passwordFile = "/run/secrets/vars/shared/mail-accounts/lutz.plain";
            };

            # ── M29b: it remembers, it can look things up, it can draw ──────
            #
            # The wiki takes uid 3039 — the first number M29 deliberately left
            # free — because a git repository on zdata needs a stable owner.
            memory.enable = true;

            # ── THE PAPER ARCHIVE (M32b), AND IT COSTS NOTHING ──────────────
            #
            # The same point-to-point argument one leg over: the host's route to
            # 10.0.90.32 is `via 10.0.50.1`, so `doc0` keeps the query inside the
            # machine.  Unlike `web_search` this one never leaves the house, and
            # unlike `generate_image` it evicts nothing — it is a database query
            # against a container that is already running.
            #
            # NO DELETE AND NO UPLOAD BY CONSTRUCTION, not by the model behaving.
            # The token belongs to a non-superuser account with four `view_*`
            # permissions plus, since 2026-12-24, `change_document` and
            # `add_correspondent`, so a person can tell Hermes "that passport is
            # not from BRAUN" (`documents.write`).  DELETE and the upload endpoint
            # still answer 403.  Tags, types and the access tag are guarded in
            # mneme (documents_write.py).
            documents.enable = true;
            documents.write = true;
            documents.url = "http://[fdca:fe95::2]:28981";
            # By generator name: the module asks clan for the path. A literal path here went
            # stale when clan's layout changed, and document search was off for five weeks.
            documents.tokenGenerator = "paperless-mneme-token";
          };

          # sgo: her own mailbox, calendars, notes and files; the shared ledger with her own token.
          principals.sgo = {
            uid = 3053;
            port = 11437;
            exposeOn = [
              {
                name = "hermes-sgo";
                address = "fdca:fe9b::1";
                allowedSource = "fdca:fe9b::2";
              }
            ];
            finance = {
              url = "http://[fdca:fe9a::2]";
              hostHeader = "finance.goclan.org";
            };
            calendar = {
              url = "http://[fdca:fe99::2]/remote.php/dav/";
              hostHeader = "cloud.goclan.org";
              user = "sgo";
              notesAndFiles = true;
              collective = "GoFamily";
            };
            mail = {
              host = "fdca:fe98::2";
              tlsName = "mail.goclan.org";
              user = "sarinah@goclan.org";
              senderName = "Sarinah Go";
              # She types it at `clan vars generate`; checked against the mail server's hash.
              accountKey = "sarinah";
            };
            memory.enable = true;
            documents.enable = true;
            documents.write = true;
            documents.url = "http://[fdca:fe95::2]:28981";
            documents.tokenGenerator = "paperless-mneme-token";
          };

          # go: the family. Home Assistant's voice agent (whoever speaks) and the family's Hermes in
          # room "Go". It holds no one's own logins: the shared account `go` in Nextcloud (family
          # calendars and the GoFamily collective through group Go; provisioned with a generated
          # password in containers/nextcloud.nix), go@ (read and drafts), the paper archive only
          # where tagged `Familie`, and no ledger (asserted). No private wiki: the collective is its
          # memory, and it may only add notes to its Inbox page.
          principals.go = {
            family = true;
            # Port 11435 on the hass leg is where Home Assistant's Ollama integration already
            # points, so the voice switch needs nothing in Home Assistant.
            port = 11435;
            exposeOn = [
              # ai3, one /64 beyond karakeep's.  The hub's conversation agent.
              {
                name = "hass";
                address = "fdca:fe93::1";
                allowedSource = "fdca:fe93::2";
              }
              {
                name = "hermes-go";
                address = "fdca:fe9c::1";
                allowedSource = "fdca:fe9c::2";
              }
            ];
            # Voice requests that need several steps go to the family's Hermes, which answers in "Go".
            hermesAgent = "hermes-go";
            hermes.url = "http://[fdca:fe9c::2]:8643";
            calendar = {
              url = "http://[fdca:fe99::2]/remote.php/dav/";
              hostHeader = "cloud.goclan.org";
              user = "go";
              passwordGenerator = "nextcloud-go-password";
              # Read-only Files over the shared Go folder; notes it adds land in go's own Notes.
              notesAndFiles = true;
              collective = "GoFamily";
              collectiveInboxOnly = true;
            };
            mail = {
              host = "fdca:fe98::2";
              tlsName = "mail.goclan.org";
              user = "go@goclan.org";
              senderName = "Familie Go";
              # Typed at `clan vars generate`; checked against the mail server's hash.
              accountKey = "go";
            };
            documents.enable = true;
            documents.url = "http://[fdca:fe95::2]:28981";
            documents.tokenGenerator = "paperless-mneme-go-token";
            documents.tag = "Familie";
          };
        };

        # ── ernst: voice for Assist (M29) ───────────────────────────────
        #
        # Wyoming, not OpenAI, and that is what unblocked it.  local-ai.md
        # recorded "nothing in nixpkgs serves an OpenAI-shaped
        # /v1/audio/speech … revisit if a packaged Kokoro or Piper HTTP server
        # appears" — true, and the wrong shelf: Home Assistant speaks Wyoming
        # for speech, and 26.05 ships wyoming-piper and wyoming-faster-whisper.
        #
        # SAME LEG AS THE AGENT.  One veth carries the conversation agent, STT
        # and TTS; three services, three loopback ports, one /128 pair.
        roles.voice.machines.ernst.settings = {
          exposeOn = [
            {
              name = "hass";
              address = "fdca:fe93::1";
              allowedSource = "fdca:fe93::2";
            }
          ];
        };

        # ── ernst: image generation ─────────────────────────────────────
        #
        # ENABLED BY M21, and it is three lines because the milestone spent
        # itself on the two decisions rather than on configuration.
        #
        # THE IMAGE DECISION WENT THE OTHER WAY.  M19 left this unset pending
        # a digest to pin; the survey found nothing worth pinning.  AMD's own
        # docker.io/rocm/comfyui is built PYTORCH_ROCM_ARCH=gfx942;gfx950 and
        # has no kernels for this card at all; the best-provenance community
        # image copies ComfyUI into a volume on first run so its digest pins
        # only the first install; the one image that fits has a single GitHub
        # star.  And llama-swap — unprivileged — could never have started or
        # stopped a rootful container, which is what eviction requires.
        #
        # So ComfyUI is BUILT (service-modules/pkgs/comfyui) and spawned by
        # llama-swap like every other backend.  It is not on the podman tier,
        # takes no uid, no MAC and no address, and uid 3035 / sequence 10 /
        # 10.0.90.24 went back to M20.  Full argument in M21's PRs — see docs/history.md.
        roles.imagegen.machines.ernst.settings = {
          # Only what ComfyUI itself writes — outputs, inputs, temp, user
          # settings, an empty custom_nodes.  On zdata (invariant #7).  The
          # WEIGHTS are not here: they are declared in roles.models above and
          # live in the one hash-verified model store, which ComfyUI is
          # pointed at through a generated extra_model_paths.yaml.
          stateDir = "/srv/state/comfyui";

          # MANDATORY on this stack (torch 2.11 + ROCm 7.2, gfx1100): without it
          # SDPA cross-attention returns garbage, so images are sharp and have nothing
          # to do with the prompt, while every other signal looks healthy. Bisected
          # 2026-09-10 (CPU and this flag: an apple; default GPU path: a poster).
          # After a torch/ROCm bump, re-run the apple test before dropping it:
          # "a photograph of a red apple on a white table".
          extraArgs = ["--use-split-cross-attention"];

          # NOTHING ELSE BELONGS HERE.  --lowvram and friends are for a card
          # that has to share, and this one does not: the exclusive group
          # evicts the 21799 MiB coder model before ComfyUI is spawned, so
          # SDXL gets essentially the whole 24560 MiB.  Reaching for them
          # would be treating a broken exclusion as a memory problem.
        };

        # ── ernst: web search (M20) ─────────────────────────────────────
        #
        # The stack's only door to the open internet, and the milestone was
        # about WHERE IT SITS rather than about SearXNG.  nspawn, argued in
        # full in the role header in service-modules/local-ai.nix — short
        # version: the roadmap's premise that this would be the fleet's first
        # outbound-on-its-own-behalf service is false (Prowlarr, tubesync and a
        # whole browser engine in FlareSolverr got there first, the last of
        # them on a LOWER tier), and invariant #1's real line — as the repo has
        # actually applied it — is a killswitch requirement, which search does
        # not have.  Routing it through M3's VPN guest was considered and
        # rejected on arr/'s own eztvx.to measurement: a datacenter exit
        # makes fetches fail that otherwise succeed, and search engines are
        # harsher about it than indexers are.
        #
        # NO HOSTNAME.  It is in neither containers/traefik.nix nor
        # containers/ingress-policy.nix, because only Open WebUI ever talks to
        # it — the roadmap's own "strictly better" default position.  Nothing
        # to route, nothing to protect, and no chance of the RomM 403 shape,
        # since machine-to-machine traffic never meets Authelia.
        roles.search.machines.ernst.settings = {
          # MAC / address / uid allocated in the tables in
          # machines/ernst/networking.nix.  The DHCP reservation for
          # 02:00:00:90:00:10 → 10.0.90.24 lives on the UDM-Pro and must exist
          # BEFORE this is deployed.  M20 took sequence 10 and uid 3035 — the
          # pair M21 released back when ComfyUI turned out to need neither.
          mac = "02:00:00:90:00:10";
          uid = 3035;

          # The ONE address allowed to reach it: the Open WebUI container.
          # Everything else on VLAN 90 — including the qBittorrent microvm one
          # layer-2 hop away, whose frames never pass the UDM-Pro — is dropped
          # by the container's own firewall.
          allowedSource = "10.0.90.23";
        };

        # ── ernst: the web client ───────────────────────────────────────
        roles.webui.machines.ernst.settings = {
          # MAC / address / uid allocated in the tables in
          # machines/ernst/networking.nix.  The DHCP reservation for
          # 02:00:00:90:00:0f → 10.0.90.23 lives on the UDM-Pro and must exist
          # BEFORE this is deployed.
          mac = "02:00:00:90:00:0f";
          uid = 3034;
          agentUrl = "http://10.0.90.34:8642/v1";

          # Technitium record required BEFORE the name is typed anywhere —
          # M17's NXDOMAIN lesson.  Also in `protectedHosts` in
          # containers/ingress-policy.nix, in the same commit.
          hostName = "chat.goclan.org";

          # OIDC against Authelia, the Grafana pattern: forward-auth at the
          # edge AND real OIDC inside, so the app knows who the user is rather
          # than merely that Traefik let them past.
          oidc.enable = true;

          # Host end of THIS container's veth to ernst.  fdca:fe91::/64, one
          # /64 along from monitoring's fdca:fe90::/64, so the two
          # point-to-point links cannot be confused in a routing table.
          inferenceAddress = "fdca:fe91::1";

          # Voice in.  Points at llama-swap, so Whisper's VRAM is arbitrated
          # by the same exclusive group as everything else rather than being a
          # second, unaccounted consumer.
          speechUrl = "http://[fdca:fe91::1]:11434";

          # Image out, over the same bridge as chat and STT. The /upstream/comfyui
          # suffix is load-bearing: ComfyUI's own API (/prompt, /history, /view, /ws)
          # carries no model name, so llama-swap needs the backend in the path; it
          # still starts ComfyUI through the swap path, evicting the LLM. The websocket
          # works too (Open WebUI derives it from the same base URL).
          imageUrl = "http://[fdca:fe91::1]:11434/upstream/comfyui";

          # The checkpoint Open WebUI asks ComfyUI to load.  ASSERTED against
          # roles.models above — it must name an entry declared there with
          # `subdir = "checkpoints"`, so a typo is a build error rather than an
          # image request that fails inside ComfyUI.
          #
          # Without it, IMAGE_GENERATION_MODEL is the empty string and Open
          # WebUI's bundled workflow asks for a checkpoint that does not exist.
          imageModel = "sd_xl_base_1.0.safetensors";

          # 1024x1024 because that is what SDXL is trained at.  Open WebUI
          # defaults to 512x512, which this checkpoint degrades at — it would
          # have produced working-but-poor images, which is worse than a clean
          # failure because nothing reports it.
          imageSize = "1024x1024";

          # img2img: upload a picture with a prompt and transform it. Same
          # ComfyUI, same bridge, same checkpoint — Open WebUI just keeps
          # editing as a separate subsystem with its own enable flag, and
          # ships no default workflow for it, so the graph lives in the role.
          imageEditEnable = true;

          # ── M20: web search ───────────────────────────────────────────
          #
          # Over VLAN 90 to the searxng container, NOT over the ai0 veth —
          # that link carries traffic to llama-swap on the host and SearXNG is
          # not on it.  This is the only address in this block that is not
          # llama-swap.
          #
          # THE `/search` PATH IS REQUIRED.  Open WebUI hands this string
          # straight to its HTTP client and appends nothing; a bare base URL
          # fetches the HTML landing page and fails to decode as JSON.
          searchUrl = "http://10.0.90.24:8888/search";

          # Snippets only, no embedding — both defaults, restated here because
          # they ARE the milestone's egress decision and should be visible at
          # the call site rather than only in the role.  Open WebUI does not
          # fetch result pages, so SearXNG is the single process in this stack
          # that makes outbound connections; and nothing pulls an unpinned
          # embedding model off HuggingFace at runtime.  Full argument on the
          # `searchFetchesPages` / `searchEmbedsResults` options.
          searchFetchesPages = false;
          searchEmbedsResults = false;
        };

        # ── miralda: unchanged, and out of scope ────────────────────────
        # Phoenix iGPU (gfx1103) is missing from stock ROCm kernel libraries,
        # hence the override.  Migrating this machine to llama.cpp is a
        # separate question with a different answer — an iGPU running out of
        # shared system RAM is not the case M19 measured.
        roles.ollama.machines.miralda.settings = {
          # qwen3-coder publishes only 30b/480b — there is no 8b, which is why
          # ollama-model-loader had been failing since this was configured.
          models = ["qwen2.5-coder:7b"];
          hsaOverrideGfxVersion = "11.0.3";
          # 4096 is what this tag derives on its own; pinning it says so out
          # loud so a future model bump cannot move it silently.
          contextLength = 4096;
        };

        # Hermes: one agent per principal, on the 64K entry. MAC, address, leg and uid are rows in
        # machines/ernst/allocations.nix; each MAC needs a UDM DHCP reservation before deploy.
        # `hermes` is lgo's (02:00:00:90:00:1a -> 10.0.90.34).
        roles.hermes.machines.ernst.settings.agents.hermes = {
          mac = "02:00:00:90:00:1a";
          uid = 3045;
          model = "qwen3.6-35b-a3b-64k";
          # Through Traefik like any client; both hosts take API keys, not forward-auth.
          # Open WebUI is the one VLAN peer that may reach the API server.
          api.allowFrom = ["10.0.90.23"];
          homeAssistant.url = "https://ha.goclan.org";
          matrix = {
            homeserver = "https://matrix.goclan.org";
            userId = "@hermes:matrix.goclan.org";
            allowedUsers = ["@lgo:matrix.goclan.org"];
            # lgo's DM with @hermes.
            homeRoom = "!e3NFW9PWsdFqqYQypSK53njuPidLXUfSuhM5VRd5WgE";
          };
          media.jellyfinUrl = "https://jellyfin.goclan.org";
          media.immichUrl = "https://photos.goclan.org";
          # Token of this agent's person (hermes-go: the `go` account), from Excaliself's Settings.
          drawings.url = "https://draw.goclan.org";
          leg = {
            veth = "ai4";
            hostAddress6 = "fdca:fe97::1";
            localAddress6 = "fdca:fe97::2";
          };
          # Names the principal and the tools mneme holds for them (SOUL.md).
          toolsPrompt = "The household's memory, its paper archive, web search, lutz's mailbox, calendars, task lists, his Nextcloud notes and files, and the household ledger (Firefly) are tools whose names start with `mcp__house__`; the film, music and photo libraries are `mcp__media__`.";
          extraRules = "Record a transaction only when asked to; repeat amount, date and accounts after recording it.";
        };

        # sgo's agent: her DM with @hermes-sgo. No shell, files or code: her work goes through the house tools.
        roles.hermes.machines.ernst.settings.agents.hermes-sgo = {
          mac = "02:00:00:90:00:20";
          uid = 3052;
          model = "qwen3.6-35b-a3b-64k";
          homeAssistant.url = "https://ha.goclan.org";
          matrix = {
            homeserver = "https://matrix.goclan.org";
            userId = "@hermes-sgo:matrix.goclan.org";
            passwordGenerator = "matrix-hermes-sgo";
            passwordFile = "password";
            allowedUsers = ["@sgo:matrix.goclan.org"];
            # Her DM with @hermes-sgo.
            homeRoom = "!_3VA-HLemLXvMyr4K_2xBZWGchXX8nUZTUSDQbmsrr4";
          };
          media.jellyfinUrl = "https://jellyfin.goclan.org";
          # The server-wide read-only key lgo's agent already holds; no second prompt.
          media.jellyfinKeyGenerator = "hermes-jellyfin";
          media.immichUrl = "https://photos.goclan.org";
          # Token of this agent's person (hermes-go: the `go` account), from Excaliself's Settings.
          drawings.url = "https://draw.goclan.org";
          leg = {
            veth = "aib";
            hostAddress6 = "fdca:fe9b::1";
            localAddress6 = "fdca:fe9b::2";
          };
          disabledToolsets = ["terminal" "file" "code_execution" "browser" "computer_use" "delegation"];
          toolsPrompt = "The household's memory and shared memory, its paper archive, web search, Sarinah's mailbox, her calendars, task lists, Nextcloud notes and files, and the household ledger (Firefly) are tools whose names start with `mcp__house__`; the film, music and photo libraries are `mcp__media__`. You work for Sarinah.";
          extraRules = "Record a transaction only when asked to; repeat amount, date and accounts after recording it.";
        };

        # The family's agent: room "Go" (lgo and sgo, answers every message) and voice handoffs from
        # Home Assistant. No shell, files or code, no ledger, no photos.
        roles.hermes.machines.ernst.settings.agents.hermes-go = {
          mac = "02:00:00:90:00:21";
          uid = 3055;
          model = "qwen3.6-35b-a3b-64k";
          homeAssistant.url = "https://ha.goclan.org";
          matrix = {
            homeserver = "https://matrix.goclan.org";
            userId = "@hermes-go:matrix.goclan.org";
            passwordGenerator = "matrix-hermes-go";
            passwordFile = "password";
            allowedUsers = ["@lgo:matrix.goclan.org" "@sgo:matrix.goclan.org"];
            # Room "Go": voice handoffs land here, and it answers every message without a mention.
            homeRoom = "!DplpmH1XL8xDZmrwa6K3kCUy7jVzNVRiiS6gm9PzXMg";
            freeResponseRooms = ["!DplpmH1XL8xDZmrwa6K3kCUy7jVzNVRiiS6gm9PzXMg"];
            # Replies stay in the room instead of opening a thread per message.
            autoThread = false;
          };
          media.jellyfinUrl = "https://jellyfin.goclan.org";
          media.jellyfinKeyGenerator = "hermes-jellyfin";
          # Token of this agent's person (hermes-go: the `go` account), from Excaliself's Settings.
          drawings.url = "https://draw.goclan.org";
          leg = {
            veth = "aic";
            hostAddress6 = "fdca:fe9c::1";
            localAddress6 = "fdca:fe9c::2";
          };
          disabledToolsets = ["terminal" "file" "code_execution" "browser" "computer_use" "delegation"];
          toolsPrompt = "The household's shared memory, the family's part of the paper archive, web search, the family mailbox go@, the family calendars and task lists and the shared Go folder are tools whose names start with `mcp__house__`; the film and music library is `mcp__media__`. You work for the whole family (Lutz, Sarinah, Max), so keep anything one of them tells you in confidence out of the shared memory. You have no access to the household ledger or to anyone's own mailbox.";
        };

        # ── BOTH LAPTOPS DEFAULT TO ernst, AND ONLY miralda HAS A FALLBACK ──
        #
        # The fallback is manual: opencode reads one `model` at startup and has
        # no failover, so a second provider is what makes `/models` a recovery
        # step.  `ai-status` says which endpoints answer.
        roles.opencode.machines.miralda.settings = {
          user = "lgo";

          providers = [
            {
              id = "ernst";
              label = "llama.cpp (ernst, 32768)";
              port = 11435; # the tunnel's local end
              models = ["qwen3.6-35b-a3b-64k" "qwen3-coder-30b"];
            }
            {
              id = "local";
              label = "ollama (miralda, 4096)";
              port = 11434; # this machine's own ollama
              models = ["qwen2.5-coder:7b"];
            }
          ];

          defaultModel = "ernst/qwen3.6-35b-a3b-64k";

          # miralda keeps its own ollama (above) AND now reaches ernst, which
          # is why the two ports differ: 11434 is already taken locally, so the
          # forward lands on 11435.  Nothing is needed at the far end — the
          # inference role's `remoteClients.enable` is already on and the key
          # is `permitopen`-restricted to one loopback socket.
          tunnel.enable = true;

          # Sized for the ernst endpoint's 32768, which is where the work
          # happens.  SELECTING `local/qwen2.5-coder:7b` MAKES THIS TOO LARGE:
          # its window is 4096 and ollama truncates the head silently.  See the
          # option's description.
          contextBudgetTokens = 8000;
        };

        # jens has no local inference: its iGPU is Intel, where the ROCm stack
        # this module is built around does not apply, and a 30B MoE on CPU is
        # not something to sit in front of.  So there is one provider here and
        # no fallback — if the tunnel is down, there is no coding agent.
        roles.opencode.machines.jens.settings = {
          user = "lgo";

          providers = [
            {
              id = "ernst";
              label = "llama.cpp (ernst, 32768)";
              port = 11435;
              models = ["qwen3.6-35b-a3b-64k" "qwen3-coder-30b"];
            }
          ];

          defaultModel = "ernst/qwen3.6-35b-a3b-64k";
          tunnel.enable = true;

          # ernst serves this model at 32768 (roles.models above), so the
          # fleet default of 1000 is not conservative here, it is broken:
          # govim's own working diff measures ~2521 estimated tokens.
          contextBudgetTokens = 8000;
        };
      };

      # ── Monitoring: Prometheus / Alertmanager / Grafana + node_exporter ──
      #
      # The client role is on EVERY machine, and that is the whole design:
      # scrape targets are derived from this list, so a machine added here is
      # a machine that gets monitored — there is no target list anywhere else
      # to forget.
      #
      # `alwaysOn` is the one setting that decides whether a machine gets the
      # InstanceDown alert.  ernst is the only true.  The other three are a
      # laptop, a laptop and a handheld: `up == 0` is their normal state
      # several times a day, and alerting on it would train everyone to ignore
      # the ntfy topic that also carries "the array is degraded".
      monitoring = {
        module.input = "self";
        module.name = "@clanarchy/monitoring";

        # ernst runs the stack.  MAC and the .12 proxy address are allocated
        # in machines/ernst/allocations.nix; the DHCP reservation
        # for 02:00:00:90:00:06 → 10.0.90.14 lives on the UDM-Pro.
        roles.server.machines.ernst.settings = {
          mac = "02:00:00:90:00:06";
          proxyAddress = "10.0.90.12";

          # M7.  The identity provider, at the address allocated in the table
          # in machines/ernst/networking.nix.  Two independent things:
          #   address    — scrape it, because after M7 an Authelia that is down
          #                is every admin UI in the house being down.
          #   oidc       — Grafana logs in against it.  The LOCAL admin account
          #                stays; see the break-glass note in
          #                service-modules/monitoring.nix.
          authelia = {
            address = "10.0.90.15";
            oidc.enable = true;
            oidc.issuerUrl = "https://auth.goclan.org";
          };

          # M18.  CrowdSec, which watches the WAN entrypoint the same
          # milestone opened.
          #
          # THE ADDRESS IS TRAEFIK'S, and that is deliberate rather than a
          # copy-paste: CrowdSec runs INSIDE the traefik container's network
          # namespace, because that is the only namespace that sees the
          # pre-DNAT source address of a WAN request (br0 forwards those
          # frames at layer 2 and br_netfilter is not loaded — measured on
          # ernst 2026-09-03).  See machines/ernst/containers/crowdsec.nix.
          #
          # This is the one target that carries an alert, and the reason is
          # the asymmetry M18 introduced: Traefik or Authelia going down is an
          # outage somebody reports within minutes, while CrowdSec going down
          # is silent — the house stays up, the internet stays reachable, and
          # nothing is watching it.  Exposed and unprotected.
          crowdsec.address = "10.0.90.12";

          # M13.  Four media-stack targets, all on VLAN 90 addresses from the
          # table in machines/ernst/allocations.nix, except Ollama which is on
          # ernst itself.
          #
          # Each of these needs a matching source-restriction on the FAR end —
          # the monitoring container's address has to be permitted there, or
          # the job simply times out.  Those rules are in containers/arr/,
          # containers/jellyfin.nix and microvms/wg-qbittorrent.nix.
          # THREE, NOT THE FOUR M13 ASKED FOR.  There is deliberately no Ollama
          # target: ollama 0.32.3 answers 404 on /metrics (measured on ernst,
          # 2026-08-26), so the job could only ever be down.  The reasoning and
          # what M15 should do instead are in service-modules/monitoring.nix.
          # The UDM Pro, through unpoller in the monitoring container: its
          # address on the Services VLAN (the container's gateway). Needs the
          # view-only account `unpoller` and the unifi-unpoller prompt.
          unifi.url = "https://10.0.90.1";

          mediaStack = {
            arrAddress = "10.0.90.13";
            jellyfinAddress = "10.0.90.10";
            qbittorrentAddress = "10.0.90.11";

            # Navidrome, added 2026-09-08.  THE SAME ADDRESS AS arrAddress —
            # it is a unit inside the arr container, not a container of its
            # own — but a separate option, because placement is a decision
            # here and not a property of the module.
            #
            # THE ONLY AUTHENTICATED SCRAPE IN THIS FLEET.  Navidrome's
            # /metrics rides the ordinary application port and demands HTTP
            # Basic, so the password file is not optional; monitoring.nix
            # asserts on the pair rather than letting the job 401, because a
            # 401 presents as `up == 0` and reads as an outage.
            #
            # The path is INSIDE the monitoring container, staged there by
            # monitoring-secrets from the `navidrome-metrics` generator that
            # machines/ernst/containers/arr/ declares.  One generator, two
            # containers, two staging units — see that file for why the same
            # secret is emitted in two formats.
            navidromeAddress = "10.0.90.13";
            navidromeMetricsPasswordFile = "/run/monitoring-secrets/navidrome-metrics-password";

            # Immich, added 2026-09-11 (M22).  Its own container, its own
            # address, and — unlike Jellyfin's and Navidrome's — its own
            # METRICS PORT separate from the application, so permitting this
            # scrape permits a scrape and nothing more.
            #
            # UNVERIFIED WHEN ADDED, and that is recorded rather than smoothed.
            # 8081 and the enabling variable were read out of the built Immich
            # server, not measured against a running one — which is precisely
            # the evidence M13 had for the Ollama target that turned out to be
            # a 404.  M22's test plan checks for `immich_*` series; if they are
            # not there, this line comes out again and says so.
            immichAddress = "10.0.90.25";

            # Home Assistant, the HAOS guest (@clanarchy/haos), on VLAN 90.
            # AUTHENTICATED: /api/prometheus wants the bearer token that the
            # `haos-hass-metrics` generator holds (metrics.enable on the haos
            # instance).  The guest's hass0 allowFrom admits this container on
            # 8123.  The guest itself needs `prometheus:` in configuration.yaml.
            homeAssistantAddress = "10.0.90.27";

            # Miniflux, added with M27.  Its own container, its own address,
            # and — like Jellyfin's and Navidrome's, unlike Immich's — metrics
            # on the SAME port as the application.
            #
            # WHAT MAKES THAT ACCEPTABLE HERE is a second gate the others do
            # not have: Miniflux's own `METRICS_ALLOWED_NETWORKS` names this
            # container and nothing else, so opening the port to it opens
            # /metrics to it and not the reader API.  Both halves are set in
            # containers/miniflux.nix, and a missing second half presents as
            # `up == 0` with a silent container — check it first.
            #
            # M27'S OTHER SERVICE GETS NO TARGET, stated so the asymmetry is
            # not read as an omission: Karakeep exposes no metrics endpoint,
            # and SN3 is the rule against pointing a job at one that does not
            # exist.
            minifluxAddress = "10.0.90.28";

            # M31.  The mail server, and the first target in this list whose
            # job is NOT mainly there to answer "is it running".
            #
            # A real exporter (prometheus-postfix-exporter) rather than a
            # native endpoint, which makes it Immich's shape rather than
            # Miniflux's: its own port, its own process, and only ONE gate —
            # the container firewall — because there is no application-side
            # allowlist to get wrong.
            #
            # WHY IT IS HERE AT ALL, given SN3 sent Nextcloud, Home Assistant
            # and Karakeep away empty-handed: queue depth and deferral age
            # cannot be derived from unit state, and on ernst's residential
            # IP a filling queue is the EXPECTED failure rather than an
            # exotic one — containers/mail.nix's header carries the measured
            # reputation problem that predicts it.  A mail server that has
            # silently stopped delivering is `active (running)` the whole
            # time.
            mailAddress = "10.0.90.31";
          };

          # M19.  The inference stack — THE TARGET M13 WANTED AND COULD NOT
          # HAVE.
          #
          # M13 asked for four media-stack targets and shipped three, because
          # ollama 0.32.3 answered 404 on /metrics and a job for it could only
          # ever be `up == 0`.  llama-swap serves real metrics, so the fourth
          # arrives here instead.
          #
          # No address and no model name: the stack is on ernst itself and
          # monitoring.nix already knows how this container reaches the host,
          # and llama-swap's /metrics is a plain scrape that is up whether or
          # not a model is resident.
          localAi.enable = true;
        };

        # ernst is also a client, and the only one carrying the three optional
        # exporters: it is the machine with redundancy to lose (a zroot mirror
        # and a zdata raidz1), eight SAS/NVMe devices worth replacing before
        # they die, and the unit set — containers, secret staging, the
        # impermanence tripwire — that fails quietly if nobody looks.
        roles.client.machines.ernst.settings = {
          alwaysOn = true;
          exporters.zfs = true;
          exporters.smartctl = true;
          exporters.systemd = true;
          # M13.  ARC statistics, which the pool exporter above does NOT cover
          # — see the option's description for why the two are not
          # interchangeable.  ernst only: on a laptop this series is noise.
          exporters.arc = true;
          # Failed units INSIDE the seven nspawn containers, which
          # exporters.systemd above cannot see: it reads the host's systemd and
          # each container runs its own init.  ernst is the only machine in the
          # fleet with containers at all, so it is the only consumer.
          exporters.containers = true;
          # The podman tier (CWA, TubeSync, Storyteller, RomM, TeddyCloud),
          # by container name. See the option for the 2026-11-17 CWA deadlock
          # that was paged as a 64-hex unit name.
          exporters.podmanHealth = true;
          # The SAS9305-16i in front of zdata. It overheated unseen on
          # 2026-12-04 (106–112 °C, 98 fault resets); it has no hwmon sensor,
          # so only storcli can read it. storcli is allowed as unfree in
          # modules/roles/htpc.nix, which holds ernst's only unfree predicate.
          exporters.hba = true;
          # The FRITZ!Box SAT>IP leg Tvheadend tunes through. On 2026-12-19 the
          # onboard I226-V behind fritzlan0 detached from PCIe while the link
          # still read UP, and Live TV was dead for four days before anybody
          # noticed. See the option for why it probes the path, not the link.
          exporters.fritzSatip = true;
          # Crash loops.  ernst is where processes crash unattended: the couch
          # session relaunches Kodi on its own, and the containers restart
          # their services, so a process can die repeatedly without any unit
          # ever changing state.  The laptops have someone sitting in front of
          # them when something crashes.
          exporters.coredumps = true;
          # M18 follow-up.  SN2's IPv4-only decision, made observable instead
          # of re-measured by hand.  ernst only, and not because the other
          # machines do not matter: they ROAM, and a café network handing out
          # a v6 prefix is normal there.  ernst never leaves VLAN 90, so a
          # global address on ernst means the line itself changed — and after
          # M18 that is the event that would make every router in the house
          # reachable on a path the `wan` entryPoint does not gate.
          exporters.ipv6Guard = true;

          # M31.  The two external facts outbound mail rests on — a PTR
          # Vodafone set on request, and staying off the blocklists — both
          # of which can be lost on somebody else's schedule, silently.
          # docs/guides/mail.md shipped asking for a QUARTERLY manual
          # re-check, which is `ipv6Guard`'s own argument with a longer
          # interval: a property re-measured by hand is not monitored.
          #
          # ernst only, and not because of the mail server's address: the
          # collector reaches the mail container's resolver by name through
          # `nixos-container run`, which only works on its host.
          exporters.mailReputation = true;
        };

        # The laptops take node_exporter and nothing else.  miralda and biene
        # are ZFS machines, but a single-vdev laptop pool going degraded IS the
        # laptop dying, and ZED already reports that; smartctl re-queries every
        # device on a timer, which is a battery cost for data nobody acts on
        # before the machine is replaced anyway.
        roles.client.machines.miralda = {};
        roles.client.machines.jens = {};
        roles.client.machines.biene = {};
        roles.client.machines.birte = {};
        roles.client.machines.gerald = {};
      };

      # ── Software: browsers and email clients ─────────────────────────────
      # miralda/lgo, jens/lgo:  all five browsers, no email.
      #   librewolf/chrome home.file configs are managed here (removed from
      #   modules/users/lgo/browsers.nix to avoid duplication).
      # biene/sabine: librewolf + edge; both email clients.
      #   Firefox is already configured in modules/users/sabine.nix.
      software = let
        amo = id: {
          inherit id;
          installUrl = "https://addons.mozilla.org/firefox/downloads/latest/${id}/latest.xpi";
        };
        lgoLibrewolfExtensions = map amo ["addon@karakeep.app" "floccus@handmadeideas.org"];
        # The GL.iNet Comet KVM on ernst's iGPU HDMI (mgmt LAN). Its video is
        # WebRTC, which Chromium's managed policy otherwise forces onto relays.
        lanWebrtcSites = ["https://10.0.10.20"];
      in {
        module.input = "self";
        module.name = "@clanarchy/software";
        # ── M27's two extensions, for LibreWolf on lgo's machines ───────────
        #
        # Karakeep saves a page to karakeep.goclan.org; Floccus syncs the
        # browser's own bookmark tree into the same Karakeep.  The other three
        # browsers get the same pair through three other mechanisms — see the
        # header of modules/users/lgo/browsers.nix for the table of
        # which and why.
        #
        # THE IDs ARE WebExtension IDs, not AMO slugs, and they are the values
        # NUR's rycee.firefox-addons records for the same two add-ons — so the
        # Firefox and LibreWolf halves of this milestone install identical
        # extensions by two different routes.
        #
        # biene/sabine KEEPS THE DEFAULT `[ ]` and that is deliberate: Sabine
        # has no Karakeep account and no reason for either.  An empty list also
        # leaves `pkgs.librewolf` un-overridden there, so biene keeps the
        # cached binary rather than rebuilding a wrapper for two policy lines.
        roles.librewolf.machines.miralda.settings.extensions = lgoLibrewolfExtensions;
        roles.librewolf.machines.jens.settings.extensions = lgoLibrewolfExtensions;

        # browsers — lgo
        roles.librewolf.machines.miralda.settings.user = "lgo";
        roles.firefox.machines.miralda.settings.user = "lgo";
        roles.chromium.machines.miralda.settings = {
          user = "lgo";
          webrtcDirectSites = lanWebrtcSites;
        };
        roles.chrome.machines.miralda.settings.user = "lgo";
        roles.edge.machines.miralda = {};
        # browsers — lgo on jens, the same five
        roles.librewolf.machines.jens.settings.user = "lgo";
        roles.firefox.machines.jens.settings.user = "lgo";
        roles.chromium.machines.jens.settings = {
          user = "lgo";
          webrtcDirectSites = lanWebrtcSites;
        };
        roles.chrome.machines.jens.settings.user = "lgo";
        roles.edge.machines.jens = {};
        # browsers — lgo on gerald: the three built for aarch64. Chrome and
        # Edge are x86_64-only.
        roles.librewolf.machines.gerald.settings = {
          user = "lgo";
          extensions = lgoLibrewolfExtensions;
        };
        roles.firefox.machines.gerald.settings.user = "lgo";
        roles.chromium.machines.gerald.settings.user = "lgo";
        # browsers — deck, in birte's Desktop Mode (Plasma Bigscreen, whose
        # app list shows them).  Gaming Mode has Steam's own built-in
        # browser; these are for the session behind "Switch to Desktop".
        # Chromium carries the same hardened flags and managed policies as
        # the laptops (the overlay in lib/overlays.nix
        # now reaches unstable too), and Chrome is here for the same reason
        # it is anywhere — DRM and SSO that Chromium refuses.
        roles.chromium.machines.birte.settings.user = "deck";
        roles.chrome.machines.birte.settings.user = "deck";
        # browsers — go, on ernst's TV desktop (Plasma Bigscreen's app list):
        # Chromium only. Same hardened build and managed policies; no Chrome —
        # ernst's unfree allowance is a Steam-only predicate
        # (modules/roles/htpc.nix) and stays that way.
        roles.chromium.machines.ernst.settings.user = "go";
        # browsers — sabine
        roles.librewolf.machines.biene.settings.user = "sabine";
        roles.edge.machines.biene = {};
        # email — sabine
        roles.thunderbird.machines.biene.settings.user = "sabine";
      };
    };

    machines = {};
  };
}
