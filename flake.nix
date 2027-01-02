{
  description = "Clanarchy Standard v1";

  inputs = {
    # nixpkgs is ours and clan-core follows it, so `nix flake update` moves the fleet.
    # The nixos-unstable channel tarball, not the branch: the channel passed Hydra and the
    # NixOS system tests.
    nixpkgs.url = "https://nixos.org/channels/nixos-unstable/nixexprs.tar.xz";

    clan-core = {
      url = "https://git.clan.lol/clan/clan-core/archive/main.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    impermanence = {
      url = "github:nix-community/impermanence";
      # Its modules do not read its own nixpkgs; following keeps a third nixpkgs out of the lock.
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The microvm tier (docs/invariants.md #1); only the VPN/qBittorrent guest uses it.
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zjstatus = {
      # v0.25.0 plus one commit that silences an evaluation warning; matched to zellij 0.45.
      # Skip v0.24.0 (busy-loops the zellij server). Back to a tag at the next release.
      url = "github:dj95/zjstatus/98e95c3a60be04b93d22d61691fdd5ca2ca5c9b5";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nur = {
      url = "github:nix-community/nur";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    govim = {
      url = "github:lutzgo/govim";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The same nvf revision govim uses, so the DAG lib is consistent.
    nvf.follows = "govim/nvf";

    # sonic-tui (terminal Navidrome client) is OFF while codeberg.org is down: every deploy
    # fetches it. Restore together with its line in modules/users/lgo.nix.
    # sonic-tui = {
    #   url = "git+https://codeberg.org/thelinuxcast/sonic-tui";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };

    # The mail stack, imported only inside containers.mail.
    # Pinned to a commit: upstream main removed `mailserver.localDnsResolver` (the kresd the
    # container relies on). Swap kresd for unbound there first, then go back to `/main`.
    simple-nixos-mailserver = {
      url = "gitlab:simple-nixos-mailserver/nixos-mailserver/9004c7d9b0986719a76ca6945a718434508d7b2e";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hermes Agent, imported only inside the `hermes` container (roles.hermes of local-ai).
    # Pinned to a commit: upstream main moves daily. Its nixpkgs does not follow ours (its
    # Node overlay only builds against the revision its own lock names); bump both lines together.
    hermes-agent = {
      url = "github:NousResearch/hermes-agent/8adc0f910ce59d013ed651faa2daca717e0fa1ff";
      inputs.nixpkgs.url = "github:NixOS/nixpkgs/02c087f3fe673c9e317f206a627cb6b910336dbe";
      inputs.flake-parts.follows = "flake-parts";
      inputs.home-manager.follows = "home-manager";
    };

    # Raspberry Pi 4 support (gerald): vendor kernel, firmware, config.txt, the bootloader.
    # Deliberately NOT following our nixpkgs: its cachix holds the vendor kernel built against
    # its own pin, and gerald takes that kernel from `packages.aarch64-linux` (machines/gerald).
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi/main";

    # Steam Deck support (birte). Keep it floating: Jovian's mesa only matches a nixpkgs that
    # moves with it.
    jovian-nixos = {
      url = "github:Jovian-Experiments/Jovian-NixOS";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    flake-parts,
    clan-core,
    ...
  }: let
    # mkModuleArgs, commonBase, commonHeadful.
    machineLib = import ./lib/mk-machine.nix {inherit inputs;};
    inherit (machineLib) mkModuleArgs commonBase commonHeadful;
  in
    flake-parts.lib.mkFlake {inherit inputs;} {
      systems = ["x86_64-linux"];

      imports = [
        clan-core.flakeModules.default
        ./clan.nix
      ];

      perSystem = {
        pkgs,
        system,
        ...
      }: {
        formatter = pkgs.alejandra;

        # The same gates as scripts/check.sh, as flake checks.
        # `unsafeDiscardStringContext` keeps the evaluation without building the systems.
        checks = {
          eval-machines = pkgs.runCommand "eval-machines" {} ''
            ${pkgs.lib.concatMapStringsSep "\n" (m: "echo ${m}: ${builtins.unsafeDiscardStringContext
                inputs.self.nixosConfigurations.${m}.config.system.build.toplevel.drvPath}")
              ["miralda" "jens" "biene" "birte" "ernst" "gerald"]}
            touch $out
          '';

          # mneme's tests run at build time; this runs them without building ernst.
          mneme = pkgs.callPackage ./service-modules/pkgs/mneme {};

          # VM tests need kvm: not in CI, built by ernst's fleet-prebuild.
          #   nix build .#checks.x86_64-linux.vm-impermanence-btrfs -L
          vm-impermanence-btrfs = import ./tests/vm/impermanence.nix {
            inherit pkgs inputs;
            backend = "btrfs";
          };
          vm-impermanence-zfs = import ./tests/vm/impermanence.nix {
            inherit pkgs inputs;
            backend = "zfs";
          };
          vm-containers = import ./tests/vm/containers.nix {inherit pkgs;};

          # Builds every generated shell script, so shellcheck findings fail here instead of at
          # deploy. A filter over systemPackages by name prefix; add a prefix for a new naming scheme.
          scripts = let
            inherit (pkgs.lib) filter hasPrefix elem concatLists;
            named = [
              "ai-status"
              "rom-import"
              "course-import"
              "photo-import"
              "music-stage"
              "storyteller-stage"
            ];
            ours = p:
              (p.name or null)
              != null
              && (hasPrefix "clanarchy-" p.name
                || hasPrefix "steamos-" p.name
                || elem p.name named);
            forMachine = m:
              filter ours inputs.self.nixosConfigurations.${m}.config.environment.systemPackages;
            # Not gerald: its scripts are aarch64, and CI has no aarch64 builder.
            all = concatLists (map forMachine ["miralda" "jens" "biene" "birte" "ernst"]);
            scriptsFound =
              if all == []
              then throw "checks.scripts: the filter matched nothing — did a naming scheme change?"
              else all;
          in
            pkgs.runCommand "scripts-build" {buildInputs = scriptsFound;} ''
              touch $out
            '';

          # Declares one container of each tier and asserts the units that come out.
          container-modules = let
            t = import ./tests/container-modules.nix {
              inherit (pkgs) lib;
              nixpkgs = inputs.nixpkgs;
            };
            svc = n: t.systemd.services.${n};
            has = hay: needle: pkgs.lib.hasInfix needle hay;
            must = name: cond:
              if cond
              then ""
              else throw "container-modules: ${name}";
          in
            pkgs.runCommand "container-modules-test" {} ''
              ${must "widget-dirs guards the state mount"
                (has (svc "widget-dirs").script "findmnt --noheadings --output SOURCE --target /srv/state")}
              ${must "widget-dirs refuses the wrong source"
                (has (svc "widget-dirs").script "!= zdata/state"
                  && has (svc "widget-dirs").script "exit 1")}
              ${must "widget-dirs installs with numeric ownership"
                (has (svc "widget-dirs").script "install -d -o 3099 -g 3099 -m 0700 /srv/state/widget")}
              ${must "widget-dirs blocks the container"
                (pkgs.lib.elem "container@widget.service" (svc "widget-dirs").requiredBy)}
              ${must "widget-dirs is ordered after the mount"
                (pkgs.lib.elem "srv-state.mount" (svc "widget-dirs").requires)}

              ${must "gadget guards its second mount too"
                (pkgs.lib.elem "srv-photos.mount" (svc "gadget-dirs").requires)}
              ${must "gadget-secrets writes then renames"
                (has (svc "gadget-secrets").script "mv -f /run/gadget-secrets/oidc.env.tmp /run/gadget-secrets/oidc.env")}
              ${must "gadget-secrets locks the file down"
                (has (svc "gadget-secrets").script "chmod 0400")}
              ${must "a missing var does not take the container down"
                (has (svc "gadget-secrets").script "readvar() { [ -r \"$1\" ] && cat \"$1\" || true; }")}
              ${must "gadget binds its secrets directory read-only"
                (t.containers.gadget.bindMounts."/run/gadget-secrets".isReadOnly)}

              ${must "widget takes the host MAC and bridge"
                (t.containers.widget.localMacAddress
                  == "02:00:00:90:00:63"
                  && t.containers.widget.hostBridge == "br0")}
              ${must "widget pins its uid inside the container"
                (t.containers.widget.config.users.users.widget.uid == 3099)}
              ${must "the container resolver is pinned, not inherited"
                (t.containers.widget.config.systemd.network.networks."10-eth0".networkConfig.DNS == "10.0.5.3")}
              ${must "IPv6 link-local is off inside the container"
                (t.containers.widget.config.systemd.network.networks."10-eth0".networkConfig.LinkLocalAddressing == "no")}
              ${must "an interface-confined UDP rule omits -s entirely"
                (has t.containers.gadget.config.networking.firewall.extraCommands
                  "iptables -A nixos-fw -i iot9 -p udp --dport 5353 -j nixos-fw-accept")}
              ${must "a port range and a source render in iptables order"
                (has t.containers.gadget.config.networking.firewall.extraCommands
                  "iptables -A nixos-fw -i iot9 -p udp -s 10.0.20.31/32 --dport 32768:60999 -j nixos-fw-accept")}
              ${must "a ULA leg keeps the link-scope route AND its own"
                (t.containers.gadget.config.systemd.network.networks."20-ai9".routes
                  == [
                    {
                      Destination = "fdca:fe99::1/128";
                      Scope = "link";
                    }
                    {
                      Destination = "fdda::9/128";
                      Gateway = "fdca:fe99::1";
                    }
                  ])}
              ${must "a required secret fails the staging unit when empty"
                (has (svc "gadget-secrets").script "needvar")}
              ${must "a tolerant secret still stages empty"
                (has (svc "gadget-secrets").script "readvar")}
              ${must "resolved off means no DNS= on the link"
                (t.containers.doodad.config.services.resolved.enable
                  == false
                  && !(t.containers.doodad.config.systemd.network.networks."10-eth0".networkConfig ? DNS)
                  && !(t.containers.doodad.config.systemd.network.networks."10-eth0".networkConfig ? Domains))}
              ${must "a rule with no port omits --dport entirely"
                (has t.containers.gadget.config.networking.firewall.extraCommands
                  "iptables -A nixos-fw -p udp -s 192.168.178.1/32 -j nixos-fw-accept")}
              ${must "a secondary-bridge leg is enslaved by networkd, not nspawn"
                (t.systemd.network.networks."60-frit9".networkConfig.Bridge
                  == "br-test"
                  && !(t.systemd.network.networks."60-frit9".networkConfig ? KeepMaster))}
              ${must "a secondary-bridge leg carries no VLAN stanza"
                ((t.systemd.network.networks."60-frit9".bridgeVLANs or []) == [])}
              ${must "a static secondary leg takes no DHCP and no gateway"
                ((t.containers.gadget.config.systemd.network.networks."20-frit9".networkConfig.Address or null)
                  == "192.168.178.9/24"
                  && !(t.containers.gadget.config.systemd.network.networks."20-frit9".networkConfig ? DHCP))}
              ${must "device passthrough reaches the container"
                (t.containers.gadget.allowedDevices
                  == [
                    {
                      node = "char-ttyACM";
                      modifier = "rw";
                    }
                  ])}
              ${must "a container that declares no devices gets an empty filter"
                (t.containers.widget.allowedDevices == [])}
              ${must "a v6 peer renders as ip6tables with a /128"
                (has t.containers.gadget.config.networking.firewall.extraCommands
                  "ip6tables -A nixos-fw -p tcp -s fdca:fe99::1/128 --dport 3000 -j nixos-fw-accept")}
              ${must "a v4 peer is never handed to ip6tables"
                (!(has t.containers.gadget.config.networking.firewall.extraCommands
                  "ip6tables -A nixos-fw -p tcp -s 10.0.90.12"))}
              ${must "the short form still renders exactly as before"
                (has t.containers.widget.config.networking.firewall.extraCommands
                  "iptables -A nixos-fw -p tcp -s 10.0.90.12/32 --dport 8080 -j nixos-fw-accept")}

              ${must "the firewall admits only the named peer"
                (has t.containers.widget.config.networking.firewall.extraCommands
                  "-s 10.0.90.12/32 --dport 8080 -j nixos-fw-accept")}
              ${must "the container opens no ports by default"
                (t.containers.widget.config.networking.firewall.allowedTCPPorts == [])}

              ${must "the VLAN backstop is idempotent and non-fatal"
                (pkgs.lib.any (c: has c "-" && has c "bridge vlan add dev vb-widget vid 90 pvid untagged")
                  (svc "container@widget").serviceConfig.ExecStartPost)}
              ${must "the host veth keeps its master"
                (t.systemd.network.networks."60-vb-widget".networkConfig.KeepMaster)}

              ${must "the ULA leg exists on both ends"
                (t.containers.gadget.extraVeths.ai9.hostAddress6
                  == "fdca:fe99::1"
                  && t.containers.gadget.extraVeths.ai9.localAddress6 == "fdca:fe99::2")}
              ${must "the ULA leg does not gate wait-online"
                (t.containers.gadget.config.systemd.network.networks."20-ai9".linkConfig.RequiredForOnline == "no")}

              ${must "a VLAN leg gets an addressless extraVeth"
                (t.containers.gadget.extraVeths ? iot9
                  && t.containers.gadget.extraVeths.iot9.hostAddress6 == null)}
              ${must "a VLAN leg is tagged on the host side under its plain name"
                (t.systemd.network.networks."60-iot9".bridgeVLANs
                  == [
                    {
                      VLAN = 20;
                      PVID = 20;
                      EgressUntagged = 20;
                    }
                  ])}
              ${must "a VLAN leg gets the same idempotent backstop"
                (pkgs.lib.any (x: has x "bridge vlan add dev iot9 vid 20 pvid untagged")
                  (svc "container@gadget").serviceConfig.ExecStartPost)}
              ${must "a VLAN leg takes DHCP but REFUSES its default route"
                (let
                  n = t.containers.gadget.config.systemd.network.networks."20-iot9";
                in
                  n.networkConfig.DHCP
                  == "ipv4"
                  && n.dhcpV4Config.UseGateway == false
                  && n.dhcpV4Config.UseRoutes == false)}
              ${must "a VLAN leg pins its MAC and does not gate wait-online"
                (let
                  n = t.containers.gadget.config.systemd.network.networks."20-iot9";
                in
                  n.linkConfig.MACAddress
                  == "02:00:00:20:00:09"
                  && n.linkConfig.RequiredForOnline == "no")}

              ${must "podman gets a prebuilt netns, not its own network"
                (pkgs.lib.elem "--network=ns:/run/netns/doohickey"
                  t.virtualisation.oci-containers.containers.doohickey.extraOptions)}
              ${must "both images share the one namespace"
                (pkgs.lib.elem "--network=ns:/run/netns/doohickey"
                  t.virtualisation.oci-containers.containers.doohickey-db.extraOptions)}
              ${must "podman runs rootful and unmapped"
                (pkgs.lib.elem "--user=3098:3098"
                  t.virtualisation.oci-containers.containers.doohickey.extraOptions)}
              ${must "dhcpcd does not rewrite the host resolv.conf"
                (has (svc "doohickey-dhcp").serviceConfig.ExecStart "--nohook resolv.conf")}
              ${must "the netns defaults to DROP"
                (has (svc "doohickey-netns").script "iptables -P INPUT DROP")}
              ${must "the netns admits the named peer"
                (has (svc "doohickey-netns").script "-s 10.0.90.12/32 --dport 8080 -j ACCEPT")}
              ${must "the podman host end is bridged, not KeepMaster"
                (t.systemd.network.networks."60-vb-doohickey".networkConfig.Bridge == "br0")}
              ${must "the healthcheck polls rather than blocking the unit"
                (has (svc "doohickey-healthy").script "podman inspect")}

              touch $out
            '';
        };

        devShells.default = pkgs.mkShell {
          packages = with pkgs;
            [
              clan-core.packages.${system}.clan-cli
              alejandra
              nix-diff # name what moved in a drv (docs/guides/updating-the-fleet.md)
              nh # nh search, nh os build + dix diff, nh clean. Never `nh os switch`: it skips clan vars.
              starship
              git
              jujutsu # the VCS front end for this repo (docs/guides/jj-workflow.md)
              openssh
              age-plugin-yubikey # sops re-encryption with YubiKey recipients
              sops # manual key rotation / recipient management
            ]
            ++ builtins.attrValues (import ./lib/devshell.nix {inherit pkgs;});

          # Environment only; the commands are executables (lib/devshell.nix).
          shellHook = ''
            # age identity incl. the AGE-PLUGIN-YUBIKEY stub, for clan/sops.
            export SOPS_AGE_KEY_FILE="''${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/keys.txt"
            # Point gpg-agent's pinentry at this TTY, or card-backed ssh signing
            # fails silently from a new shell.
            echo UPDATESTARTUPTTY | gpg-connect-agent >/dev/null 2>&1 || true
            # The shared prompt, unless the user already has one configured.
            export STARSHIP_CONFIG="''${STARSHIP_CONFIG:-${./modules/shell/starship.toml}}"
            # `nix develop` drops into bash; give it the prompt too.
            if [[ $- == *i* ]]; then eval "$(starship init bash)"; fi
          '';
        };
      };

      # Machines: module args + shared imports (lib/mk-machine.nix) + machine-specific files.

      clan.machines.miralda = {
        imports =
          [(mkModuleArgs {})]
          ++ commonHeadful
          ++ [
            ./modules/themes
            ./modules/wallpapers/nix-anarchy.nix
            ./modules/profiles/lgo-workstation.nix # what miralda and jens share
            ./modules/wallpapers/hokusai.nix
            ./machines/miralda/configuration.nix
            ./machines/miralda/disko.nix
          ];
      };

      # jens: Framework 12 (Intel, convertible); the same as miralda from the user's side.
      clan.machines.jens = {
        imports =
          [(mkModuleArgs {})]
          ++ commonHeadful
          ++ [
            ./modules/themes
            ./modules/wallpapers/nix-anarchy.nix
            ./modules/profiles/lgo-workstation.nix # what miralda and jens share
            ./modules/wallpapers/hokusai.nix
            ./modules/wifi.nix
            ./machines/jens/configuration.nix
            ./machines/jens/disko.nix
          ];
      };

      clan.machines.biene = {
        imports =
          [(mkModuleArgs {})]
          ++ commonHeadful
          ++ [
            ./modules/wifi.nix
            ./machines/biene/configuration.nix
            ./machines/biene/disko.nix
            ./machines/biene/stylix.nix
            ./machines/biene/wallpapers.nix
          ];
      };

      # birte: Steam Deck OLED; Jovian Gaming Mode, Plasma Bigscreen as Desktop Mode.
      clan.machines.birte = {
        imports =
          [(mkModuleArgs {})]
          ++ commonHeadful
          ++ [
            inputs.jovian-nixos.nixosModules.default
            ./modules/wifi.nix
            ./machines/birte/configuration.nix
            ./machines/birte/disko.nix
            ./machines/birte/jovian.nix
            ./modules/desktop/plasma-bigscreen.nix
            ./modules/desktop/kodi.nix
            ./modules/themes
            ./machines/birte/deck.nix
            ./modules/retrodeck/romm-esde-bridge.nix
          ];
      };

      # gerald: CrowPi L with a Raspberry Pi 4 (aarch64); lgo's tinkering and teaching box.
      # The nixos-raspberrypi modules read `nixos-raspberrypi` as a module arg.
      clan.machines.gerald = {
        imports =
          [(mkModuleArgs {extraArgs = {inherit (inputs) nixos-raspberrypi;};})]
          ++ commonHeadful
          ++ (with inputs.nixos-raspberrypi.nixosModules; [
            nixpkgs-rpi # pkgs.rpi; the modules expect it. Take packages from `packages.*` instead (cached)
            inputs.nixos-raspberrypi.lib.inject-overlays
            trusted-nix-caches
            raspberry-pi-4.base
            raspberry-pi-4.display-vc4
            raspberry-pi-4.bluetooth
            raspberry-pi-4.wireless
          ])
          ++ [
            ./modules/themes
            ./modules/wallpapers/nix-anarchy.nix
            ./modules/wallpapers/hokusai.nix
            ./machines/gerald/configuration.nix
            ./machines/gerald/disko.nix
            ./machines/gerald/tinkering.nix
          ];
      };

      # ernst: homelab server. commonBase only (no workstation apps).
      clan.machines.ernst = {
        imports =
          [(mkModuleArgs {})]
          ++ commonBase
          ++ [
            ./machines/ernst/configuration.nix
            ./machines/ernst/disko.nix
            ./machines/ernst/hardware-configuration.nix
            ./machines/ernst/networking.nix
            ./machines/ernst/htpc.nix
            # seat1: a login console on the KVM (iGPU head + KVM keyboard/mice).
            ./machines/ernst/kvm-console.nix
            # Stylix for the TV greeter. Here because the module comes from `inputs`, which cannot be
            # used in an `imports` list inside a machine file.
            inputs.stylix.nixosModules.stylix
            ./modules/themes/default.nix
            # clanarchy.display, for the greeter's output scale.
            ./modules/hardware/display.nix
            ./machines/ernst/courses.nix
            ./machines/ernst/yt-audio.nix
            ./machines/ernst/disc-rip.nix
            # Prebuilds every machine so the cache has them before a deploy.
            ./machines/ernst/fleet-prebuild.nix
            # A daily ntfy notice when a model that could replace the resident one appears.
            ./machines/ernst/model-watch.nix
            # A daily ntfy notice for new High/Critical CVEs in the fleet's runtime closures.
            ./machines/ernst/cve-watch.nix
            # A daily ntfy notice when a pinned upstream (t3mujinpack) publishes a release.
            ./machines/ernst/release-watch.nix
            ./machines/ernst/zellij.nix # lgo's zellij for root/admin/go
            ./machines/ernst/containers/jellyfin.nix
            # The *arr stack: one container declared in common.nix, merged from the other files.
            ./machines/ernst/containers/arr/common.nix
            ./machines/ernst/containers/arr/storage.nix
            ./machines/ernst/containers/arr/users.nix
            ./machines/ernst/containers/arr/video.nix
            ./machines/ernst/containers/arr/indexers.nix
            ./machines/ernst/containers/arr/music.nix
            ./machines/ernst/containers/arr/books.nix
            ./machines/ernst/containers/arr/mediathek-get.nix
            ./machines/ernst/containers/arr/lifecycle.nix
            ./machines/ernst/containers/traefik.nix
            ./machines/ernst/containers/authelia.nix
            ./machines/ernst/containers/tvheadend.nix
            ./machines/ernst/containers/tubesync.nix
            ./machines/ernst/containers/storyteller.nix
            ./machines/ernst/containers/romm.nix
            # Calibre-Web-Automated (podman; not in nixpkgs).
            ./machines/ernst/containers/cwa.nix
            # TeddyCloud: the Toniebox reaches it directly on :443, not via Traefik.
            ./machines/ernst/containers/teddycloud.nix
            # CrowdSec, inside the traefik container's netns; it co-defines containers.traefik.
            ./machines/ernst/containers/crowdsec.nix
            # Immich: public without forward-auth (phone apps, TV add-on, shared links).
            ./machines/ernst/containers/immich.nix
            ./machines/ernst/containers/immich-face-albums.nix
            ./machines/ernst/containers/immich-month-albums
            # Nextcloud: public without forward-auth (WebDAV clients cannot follow a 302).
            ./machines/ernst/containers/nextcloud.nix
            # gethomepage. It co-defines containers.arr, where the *arr API keys are staged.
            ./machines/ernst/containers/homepage.nix
            # Miniflux: the intake half of the reading stack.
            ./machines/ernst/containers/miniflux.nix
            # Karakeep: bookmarks and archives; has a point-to-point leg to llama-swap (clan.nix).
            ./machines/ernst/containers/karakeep.nix
            # Paperless-ngx. Its consumption inbox is a Nextcloud external-storage folder, and its
            # `doc0` leg lets mneme search it.
            ./machines/ernst/containers/paperless.nix
            # Mail for @goclan.org. Does not ride Traefik: own UDM DNATs, fail2ban inside the container.
            ./machines/ernst/containers/mail.nix
            ./machines/ernst/containers/matrix.nix
            ./machines/ernst/containers/ovumcy.nix
            ./machines/ernst/containers/excaliself.nix
            ./machines/ernst/containers/collabora.nix
            ./machines/ernst/containers/rtc.nix
            ./machines/ernst/containers/firefly.nix
            # Imported here: `inputs` reaches a machine module via _module.args, and reading that
            # from an `imports` list is infinite recursion.
            inputs.microvm.nixosModules.host
            ./machines/ernst/microvms/wg-qbittorrent.nix
          ];
      };
    };
}
