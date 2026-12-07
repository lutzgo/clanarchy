{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  cfg = config.clanarchy.users.lgo;
  # A machine's ZeroTier address, from the clan var — never a literal, because
  # moving the controller renumbers all of them (see clan.nix).
  zt = m: lib.trim (builtins.readFile ../../vars/shared/zerotier-ip-${m}-zerotier/ip/value);

  # CRX install via first_run_tabs: patched chromium reads /etc/chromium/initial_preferences;
  # --extension-mime-request-handling=always-prompt-for-install (baked in the
  # lib/overlays.nix overlay, applied to every machine by modules/base.nix).
  #
  # THIS IS THE SECOND OF TWO CHROMIUM MECHANISMS, and the belt-and-braces one.
  # The first is the chromium-crx user service in
  # modules/users/lgo/browsers.nix, which downloads each CRX and installs it
  # silently.  This one opens a tab per CRX on first run so a human sees and
  # confirms each install.  Both read modules/users/lgo/chromium-extensions.nix,
  # so they can no longer drift apart.
  chromiumExts = import ./lgo/chromium-extensions.nix;
  chromiumFirstRunTabs =
    map (e: e.crx or (chromiumExts.webStore pkgs.ungoogled-chromium.version e.id))
    chromiumExts.list;

  # ── google-chrome's extensions, which need a THIRD mechanism (M27) ─────────
  #
  # Chrome is the one browser here where neither of the two above works:
  # home-manager asserts against `programs.chromium.extensions` for
  # google-chrome on Linux, and `initial_preferences` is a NixOS-patched
  # chromium behaviour that stock Chrome does not have.  What stock Chrome DOES
  # honour, and ungoogled-chromium does not, is the enterprise policy tree —
  # so this is the one place in the fleet where an ExtensionSettings policy is
  # the right answer rather than a dead letter.
  #
  # `normal_installed`, NOT `force_installed`.  Both install the extension;
  # force_installed additionally makes it impossible to disable or remove from
  # chrome://extensions.  Nothing here is a security control that has to
  # survive its own user — these are two conveniences — and an extension a
  # human cannot turn off is a support problem waiting to happen.
  #
  # ONLY M27's TWO.  Chrome's stated role in this fleet is "work, DRM and SSO
  # that Chromium refuses" and it deliberately carries no hardening; uBlock,
  # KeePassXC and Vimium are NOT added here, because widening what Chrome is
  # for is a separate decision from keeping one bookmark tree consistent
  # across browsers.
  chromeManagedExtensions = {
    "kgcjekpmcjjogibpjebkhaanilehneje" = {
      # Karakeep
      installation_mode = "normal_installed";
      update_url = "https://clients2.google.com/service/update2/crx";
    };
    "fnaicdffflnofjppbagibeoednhnbjhg" = {
      # floccus bookmarks sync
      installation_mode = "normal_installed";
      update_url = "https://clients2.google.com/service/update2/crx";
    };
  };
in {
  imports = [
    ../caldav-sync.nix
    # M31.  Declares the shared @goclan.org mailbox generator, which is what
    # makes `mail-accounts/lutz.plain` decryptable on THIS machine — a clan
    # var reaches only the machines whose configuration declares its
    # generator.  aerc reads it through `passwordCommand`; see
    # ./lgo/console-desktop.nix.
    #
    # The same file is imported by machines/ernst/containers/mail.nix, which
    # is the other end of the same secret.  Nix dedupes `imports` by path, so
    # that is one generator, not two — and it has to be, because two would
    # each prompt separately for lutz's password and nothing would keep the
    # answers equal.
    ../mail-accounts.nix
    # KeePassXC settings + KeeShare signing key (clan var). Inert unless
    # clanarchy.users.lgo.enable.
    ./lgo-keepassxc.nix
  ];

  options.clanarchy.users.lgo = {
    enable = lib.mkEnableOption "lgo power user profile (Umbriel, browsers, devtools, Noctalia)";
  };

  config = lib.mkIf cfg.enable {
    # nushell must be in /etc/shells for accounts-daemon to enumerate lgo.
    # Without it the greeter can't list them; they'd have to type the username every login.
    environment.shells = [pkgs.nushell];

    # gvfs, for yazi's gvfs plugin (modules/users/lgo/yazi.nix): MTP phones,
    # cameras, USB drives and WebDAV/SMB/SFTP mounts. The nixpkgs build carries
    # all of those backends (libmtp, libsoup, samba). System-level because the
    # daemons are D-Bus services, which is why it sits here and not in yazi.nix.
    services.gvfs.enable = true;

    # CalDAV sync: push org TODOs/habits to Nextcloud as VTODO entries.
    clanarchy.caldavSync = {
      enable = true;
      nextcloudHost = "cloud.goclan.org";
      calendarName = "lgorg2";
      username = "lgo";
      orgNoteDir = "goclan/notes";
      syncFiles = ["todo.org" "habits.org"];
      journalDir = "goclan/notes/journal";
    };

    # Declare nvf's vim.* option namespace for all HM users on this machine.
    # Must be at the NixOS level (sharedModules) so the options exist before
    # any per-user config (common.nix / variants) references them.
    home-manager.sharedModules = [inputs.govim.homeManagerModules.nvf];

    users.users.lgo = {
      isNormalUser = true;
      extraGroups =
        (import ../../lib/people.nix).wheelFor "lgo"
        ++ ["networkmanager" "video" "audio" "input"]
        # `podman` grants access to /run/docker.sock when the Docker-compatible
        # socket is enabled — required for rootless `docker compose`.
        ++ lib.optional config.clanarchy.apps.containers.enable "podman";
      shell = pkgs.nushell;
      hashedPasswordFile = config.clan.core.vars.generators.lgo-password.files."hashed-password".path;
      openssh.authorizedKeys.keys = [
        (builtins.readFile ../../machines/miralda/clanarchy_admin.pub)
        (builtins.readFile ../../machines/miralda/yubikey_ed25519.pub)
      ];
    };

    # M31.  aerc runs as `lgo` and reads the mailbox password through
    # `passwordCommand`, so the 0400 plaintext has to be owned by `lgo` on
    # this machine — root ownership would mean aerc could not open it, which
    # presents as an IMAP login failure and looks exactly like a wrong
    # password.  ernst leaves this at `root`; nothing there reads it.
    clanarchy.mail.accounts.enable = true;
    clanarchy.mail.accounts.plaintextOwner = "lgo";

    # Clan vars: lgo password generator
    clan.core.vars.generators.lgo-password = {
      files."hashed-password" = {
        secret = true;
        neededFor = "users";
      };
      prompts."password" = {
        description = "Password for the lgo user (used for sudo and local console login)";
        type = "hidden";
      };
      script = ''
        ${pkgs.mkpasswd}/bin/mkpasswd -m sha-512 "$(cat "$prompts/password")" > "$out/hashed-password"
      '';
      runtimeInputs = [pkgs.mkpasswd];
    };

    # Impermanence paths for lgo
    environment.persistence."/persist".users.lgo = {
      directories = [
        ".gnupg" # GPG keyring with YubiKey stubs
        ".claude" # Claude Code credentials + session data
        ".config" # gh auth token, noctalia/zellij settings, etc.
        ".local/share"
        ".cache/noctalia" # shell-state.json (version tracking → no wizard/changelog on rollback)
        ".cache/zellij" # compiled WASM + plugin permission cache (avoids "Allow?" prompt on boot)
        ".local/state/nvim" # undo history, shada, swap — lost on rollback without this
        "Pictures" # includes Wallpapers/ subdirectory
        "Documents"
        "Downloads"
        "Music"
        "Videos"
        "Desktop"
        "Projects"
        "Public"
        "citizengo"
        # Nextcloud sync folder for cloud.goclan.org, next to citizengo's.
        # Unpersisted it is wiped by the @home rollback on every boot, and the
        # client then reports "The folder /home/lgo/goclan/ doesn't exist".
        "goclan"
      ];
      files = [
        ".age/yubikey-identity.txt" # PIV-backed age identity (recipient stored in clan vars)
      ];
    };

    # claude-code is unfree. Installed at the NixOS level, where the machine's
    # own `nixpkgs.config.allowUnfree` applies (set per machine — clan.nix's
    # pkgsForSystem does not reach deployed configurations; see the note there).
    environment.systemPackages = [pkgs.claude-code];

    # Chromium initial_preferences: prompt to install lgo's extensions on first run.
    # The privacy policies (managed/privacy.json) live in service-modules/software.nix
    # (chromium role) — they apply to all users on any machine with Chromium.
    # The extension list is lgo-specific and lives here.
    environment.etc."chromium/initial_preferences".text =
      builtins.toJSON {first_run_tabs = chromiumFirstRunTabs;};

    # google-chrome's managed policy (M27).  See `chromeManagedExtensions` in
    # the let block for why Chrome needs a third mechanism and why these are
    # `normal_installed`.
    #
    # /etc/opt/chrome/policies/managed/ IS CHROME'S PATH, not Chromium's.  The
    # two trees are separate and a policy in the wrong one is silently ignored
    # — `chrome://policy` showing an empty table is what that looks like.  The
    # Chromium tree (/etc/chromium/policies/managed/privacy.json) is written by
    # the chromium role in service-modules/software.nix and is untouched by
    # this.
    #
    # A SEPARATE FILE RATHER THAN A `default.json`: the managed directory is
    # read as a whole and the files are merged, so a distinct name keeps this
    # user-scoped list from colliding with anything a future machine-wide
    # Chrome policy wants to set.
    #
    # NOTE THE SCOPE MISMATCH, which is pre-existing and shared with
    # initial_preferences above: /etc is machine-wide while this list is
    # lgo-specific.  It is harmless on miralda and jens, which are lgo's
    # machines; it would not be on a machine with a second Chrome user, and
    # that is the point at which this moves into the software role with a
    # `user` setting.
    environment.etc."opt/chrome/policies/managed/lgo-extensions.json".text =
      builtins.toJSON {ExtensionSettings = chromeManagedExtensions;};

    # Reset ~/.config/chromium/First Run on extension list change (hash in /persist).
    systemd.services.chromiumFirstRun = {
      description = "Reset Chromium first-run sentinel on extension config change";
      wantedBy = ["multi-user.target"];
      after = ["local-fs.target"];
      serviceConfig.Type = "oneshot";
      script = let
        hash = builtins.hashString "sha256" (builtins.toJSON chromiumFirstRunTabs);
      in ''
        HASH_FILE="/persist/chromium-config.hash"
        EXPECTED="${hash}"
        if [ ! -f "$HASH_FILE" ] || [ "$(cat "$HASH_FILE" 2>/dev/null)" != "$EXPECTED" ]; then
          for d in /home/*; do
            rm -f "$d/.config/chromium/First Run"
          done
          echo "$EXPECTED" > "$HASH_FILE"
        fi
      '';
    };

    # Home Manager configuration
    home-manager.extraSpecialArgs = {inherit inputs;};
    home-manager.users.lgo = {
      pkgs,
      inputs,
      config,
      lib,
      ...
    }: let
      c = config.lib.stylix.colors;

      zjstatus-wasm = "${inputs.zjstatus.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/zjstatus.wasm";

      zellij-autolock = pkgs.fetchurl {
        url = "https://github.com/fresh2dev/zellij-autolock/releases/download/0.2.2/zellij-autolock.wasm";
        sha256 = "194fgd421w2j77jbpnq994y2ma03qzdlz932cxfhfznrpw3mdjb9";
      };

      # ── zjstatus bar construction ────────────────────────────────────────
      #
      # The powerline caps are spelled as \u escapes rather than typed as
      # literal characters.  They live in the Private Use Area (U+E0B6 /
      # U+E0B4), and PUA code points in this file have been silently dropped
      # by a rewrite before now — the failure mode is a bar full of stray
      # spaces, with a diff that looks like it changed nothing.  Escapes
      # round-trip through anything.
      plGlyph = code: builtins.fromJSON ''"\u${code}"'';
      capL = plGlyph "e0b6"; # rounded cap, opening
      capR = plGlyph "e0b4"; # rounded cap, closing

      # Every widget on the bar is one capsule: cap, bold text on a colour,
      # cap back to the bar background.  Defining it once is the whole reason
      # the format strings below are one line each rather than three
      # near-identical hex repetitions per widget.
      #
      # `$name` references are zjstatus's own colour variables, declared as
      # `color_<name>` in the plugin block.  Declaring the palette once there
      # and referring to it by name means a Stylix theme change rewrites six
      # values instead of forty inline hex codes.
      capsule = colour: text: "#[fg=${colour},bg=$bg]${capL}#[fg=$bg,bg=${colour},bold] ${text} #[fg=${colour},bg=$bg]${capR}";

      fzf-zellij-src = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/k-kuroguro/fzf-zellij/main/bin/fzf-zellij";
        sha256 = "00xbfr53czs511151xfim13w8syrgpsqy8kkl7y3cbklggr4ammn";
      };
      fzf-zellij = pkgs.writeShellScriptBin "fzf-zellij" (builtins.readFile fzf-zellij-src);
    in {
      imports = [
        # Browser stack: ungoogled-chromium, librewolf config, firefox+arkenfox,
        # google-chrome, and KeePassXC native messaging for all four browsers.
        ./lgo/browsers.nix
        # Console desktop tools: aerc (TUI email), oama (Gmail OAuth2), w3m (HTML mail).
        ./lgo/console-desktop.nix
        # yazi: Stylix theme, plugins (archives, gvfs mounts, previewers),
        # nvim + zellij integration. Its gvfs daemon is enabled below.
        ./lgo/yazi.nix
        # Modern CLI: bat, eza, dust, btm, zoxide, delta, tldr, drill, uutils…
        ./lgo/cli.nix
      ];

      clanarchy.consoleDesktop.enable = true;

      home.username = "lgo";
      # Umbriel, keyboard-driven, in lgo's look (modules/desktop/umbriel-hm.nix).
      clanarchy.umbriel = {
        flavour = "keyboard";
        lgoLook = true;
      };
      home.homeDirectory = "/home/lgo";
      home.stateVersion = "25.11";

      home.sessionVariables = {
        EDITOR = "nvim";
        VISUAL = "nvim";
      };

      # govim — configure via programs.nvf.settings (nvf's HM module namespace).
      # settings accepts the same vim.* options as nvf.lib.neovimConfiguration,
      # including imports, so we pull in govim's common + default modules directly.
      # The Stylix base16 override replaces the catppuccin-mocha hardcoded in common.nix.
      programs.nvf = {
        enable = true;
        settings = {
          imports = [
            "${inputs.govim}/modules/common.nix"
            "${inputs.govim}/modules/variants/default.nix"
          ];

          # Disable catppuccin from common.nix; apply Stylix palette via nvim-base16.
          vim.theme = lib.mkForce {
            enable = false;
            name = "catppuccin";
            style = "mocha";
            transparent = false;
          };
          # yazi inside Neovim, as a float. NOT <leader>y — govim has that
          # as yank-to-clipboard; nvf's defaults are free: <leader>- (at the
          # current file), <leader>cw (nvim's cwd), <C-Up> (resume). Oil keeps
          # <leader>e.
          vim.utility.yazi-nvim.enable = true;
          vim.extraPlugins = {
            base16-nvim = {
              package = pkgs.vimPlugins.base16-nvim;
            };
          };
          # nvim-base16 expects hex without '#' — Stylix provides exactly that.
          # DAG helpers from nvf (pinned via govim/nvf in flake.nix).
          vim.luaConfigRC.stylixTheme = inputs.nvf.lib.nvim.dag.entryAfter ["basic"] ''
            require('base16-colorscheme').setup({
              base00 = '#${c.base00}', base01 = '#${c.base01}', base02 = '#${c.base02}',
              base03 = '#${c.base03}', base04 = '#${c.base04}', base05 = '#${c.base05}',
              base06 = '#${c.base06}', base07 = '#${c.base07}', base08 = '#${c.base08}',
              base09 = '#${c.base09}', base0A = '#${c.base0A}', base0B = '#${c.base0B}',
              base0C = '#${c.base0C}', base0D = '#${c.base0D}', base0E = '#${c.base0E}',
              base0F = '#${c.base0F}',
            })
          '';
        };
      };

      programs.git = {
        enable = true;
        signing.signByDefault = false; # disabled until GPG/YubiKey signing is verified working
        settings = {
          user.name = "Lutz Go";
          user.email = "lutz0go@gmail.com";
          gpg.program = "gpg2";
        };
      };

      # Jujutsu (jj) — the primary VCS front end for this repo.  Colocated
      # with git, so `.git` stays authoritative and gh/CI are unaffected;
      # see docs/guides/jj-workflow.md.
      #
      # Declared here for the same reason programs.git is: ~/.config is an
      # impermanence bind mount, and the identity must match git's exactly,
      # or a change gets two different author names depending on which of
      # the two tools happened to write it.
      #
      # Deliberately minimal.  In particular `revset-aliases."immutable_heads()"`
      # is NOT set: jj's builtin default already resolves through trunk() to
      # main@origin, and that is what mechanically enforces "never rewrite
      # what has already landed on main".  Redefining it could only weaken it.
      programs.jujutsu = {
        enable = true;
        settings = {
          user.name = "Lutz Go";
          user.email = "lutz0go@gmail.com";
        };
      };

      # GitHub CLI — auth token stored in ~/.config/gh/ (persisted via impermanence).
      programs.gh = {
        enable = true;
        settings = {
          git_protocol = "https";
          prompt = "enabled";
        };
      };

      # SSH client config — workaround for gnupg 2.4.x bug:
      # When the server advertises cert-based host keys, OpenSSH activates the
      # publickey-hostbound-v00@openssh.com extension. gnupg fails to sign with
      # card-backed ed25519 keys when this extension is active (no PKSIGN ever sent
      # to scdaemon). Two per-host overrides bypass this — either forcing plain
      # ssh-ed25519 HostKeyAlgorithms (drops the cert path so hostbound isn't
      # negotiated) or PubkeyAuthentication=unbound (opts out of the hostbound
      # extension while keeping cert host keys). See docs/guides/yubikey.md.
      programs.ssh = {
        enable = true;
        enableDefaultConfig = false;
        # ZeroTier IPs are included so that `clan machines update` (which
        # connects via ZeroTier) also picks up the override.
        settings = {
          # miralda.local AND 10.0.10.171 added 2026-11-03, when jens became
          # the machine driving deploys: `ssh root@miralda` from jens failed
          # with "Could not resolve hostname", and `miralda.local` — the name
          # that actually works for a laptop, over mDNS — was not in this
          # pattern list, so it would have re-triggered the GnuPG 2.4.x card
          # failure this block exists to prevent. Every other machine already
          # lists its .local form; miralda was the one gap.
          # Bare names for the laptops and the Deck: only ernst has a LAN DNS
          # name (fixed address); the others are reached as <name>.goclan.org,
          # Technitium AAAA records for their ZeroTier addresses, which is also
          # the name their CA-signed host certificates carry. `ssh root@jens`
          # therefore works wherever ZeroTier does; `clan ssh <m>` also tries
          # iroh first. A machine without its AAAA record does not resolve.
          "jens biene birte miralda" = {
            HostName = "%h.goclan.org";
          };
          "miralda miralda.local miralda.goclan.org 10.0.10.171 ${zt "miralda"}" = {
            HostKeyAlgorithms = "ssh-ed25519";
          };
          "biene.local biene.skynet.lan 10.0.10.105 ${zt "biene"}" = {
            HostKeyAlgorithms = "ssh-ed25519";
          };
          # jens serves a CA-signed cert host key (it has the openssh-cert
          # generator like ernst and birte), so it hits the same GnuPG 2.4.x
          # bug and needs the same opt-out rather than biene's
          # HostKeyAlgorithms form.
          #
          # This is a PATTERN LIST, and it matches the Host name typed on the
          # command line — not the resolved address. So every form that gets
          # typed has to appear, or that one form re-triggers the exact
          # failure this block exists to prevent.
          #
          #   jens.local   the name that actually works day to day. Technitium
          #                has no A record for ANY laptop — biene.skynet.lan
          #                and miralda.skynet.lan return nothing either, and
          #                only ernst.skynet.lan (a static entry) resolves.
          #                Laptops are found over mDNS.
          #   jens.skynet.lan  listed for the day that changes, not because it
          #                resolves now.
          #   10.0.10.173  DHCP, so it can move — matching biene's entry
          #                above, which carries 10.0.10.105 for the same
          #                reason. Prefer jens.local; this is here so that
          #                typing the address does not fail confusingly.
          #   fdda:…       ZeroTier, and the important one: `clan machines
          #                update` connects over ZeroTier, so leaving it out
          #                would miss the one path that actually deploys.
          "jens jens.local jens.goclan.org jens.skynet.lan 10.0.10.173 ${zt "jens"}" = {
            PubkeyAuthentication = "unbound";
          };
          "ernst ernst.local ernst.goclan.org ernst.skynet.lan 10.0.50.10 ${zt "ernst"}" = {
            PubkeyAuthentication = "unbound";
          };
          # birte serves a CA-signed cert host key like ernst, so it hits the
          # same GnuPG 2.4.x bug: without this every connection dies with
          # "signing failed for ED25519 ... agent refused operation" before
          # pinentry is ever reached. This is not a network fault, though it
          # looks exactly like one.
          #
          # ── <name>.goclan.org WAS ADDED TO ALL THREE BLOCKS, 2026-09-02 ──
          #
          # Those names did not resolve until AAAA records for each machine's
          # ZeroTier address were created in Technitium.  The moment they did,
          # they became the names actually used — clan's default target is
          # `<name>.<domain>` and the host certificates are issued for exactly
          # that principal — and every one of them bypassed the workaround:
          #
          #   ssh -G root@birte.local        -> pubkeyauthentication unbound
          #   ssh -G root@birte.goclan.org   -> pubkeyauthentication true
          #
          # ssh_config matches the Host NAME AS TYPED, never the resolved
          # address, so a pattern list covering birte.local and the ZeroTier
          # address says nothing about a third name pointing at the same host.
          # This is the failure mode already recorded for `ernst-zt` below;
          # it recurred because a new alias appeared from outside the repo.
          #
          # THE RULE: any new way of naming a machine has to be added here at
          # the same time, or it re-triggers a bug that looks like the network
          # being down.
          "birte birte.local birte.goclan.org birte.skynet.lan ${zt "birte"}" = {
            PubkeyAuthentication = "unbound";
          };
          # Stage-1 (initrd) sshd for remote zroot unlock.  Different sshd,
          # different host key from the running system — HostKeyAlias keeps
          # both entries in ~/.ssh/known_hosts without a "REMOTE HOST
          # IDENTIFICATION HAS CHANGED" panic on port switch.  Usage:
          #   ssh ernst-initrd systemd-tty-ask-password-agent --query
          "ernst-initrd" = {
            HostName = "ernst.skynet.lan";
            Port = 2222;
            User = "root";
            HostKeyAlias = "ernst-initrd";
          };

          # Reach ernst over the ZeroTier overlay (works away from home LAN,
          # or when skynet DNS is unavailable).  HostKeyAlias points at the
          # LAN name so ~/.ssh/known_hosts stays a single entry — ernst's
          # sshd serves the same host key regardless of interface.
          #
          # PubkeyAuthentication=unbound repeats the workaround from the
          # `ernst ernst.local ernst.skynet.lan ...` pattern block above:
          # the ssh_config Host name here is literally "ernst-zt", so that
          # pattern list does not match this alias, and without the override
          # openssh negotiates publickey-hostbound-v00 which makes GnuPG
          # 2.4.x refuse to sign with the card-backed ed25519 auth key
          # ("agent refused operation").
          "ernst-zt" = {
            HostName = "${zt "ernst"}";
            User = "root";
            HostKeyAlias = "ernst.skynet.lan";
            PubkeyAuthentication = "unbound";
          };
        };
      };

      # Standard XDG user directories (recreated after each ZFS rollback by HM activation).
      xdg.userDirs = {
        enable = true;
        createDirectories = true;
        setSessionVariables = true;
      };

      # Nushell — primary login shell
      programs.nushell = {
        enable = true;
        # Without this, nushell only has home.sessionVariables when something
        # above it sourced hm-session-vars.sh.  zellij started from the
        # graphical session has not: EDITOR is then the system default (nano)
        # and VISUAL, STARSHIP_CONFIG and FZF_DEFAULT_OPTS are unset.  The
        # loader is a no-op when the variables are already there.
        loadSessionVariables = true;
        extraConfig = ''
          $env.config.show_banner = false
        '';
      };

      # direnv + nix-direnv: entering the clanarchy checkout loads its devShell
      # (check, fmt, unlock, … from lib/devshell.nix) into nushell too.
      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
        enableNushellIntegration = true;
        enableZshIntegration = true;
      };

      programs.zsh = {
        enable = true;
        initContent = ''
          bindkey -v
          export KEYTIMEOUT=1
          bindkey -M viins 'C-e' vi-cmd-mode
        '';
      };

      # Zellij — multiplexer config written as raw KDL.
      # default_mode=locked means all keys pass through to the terminal by default;
      # autolock plugin locks while nvim, yazi, fzf & co run; pane focus
      # (Alt+h/j/k/l, Alt+Tab) and tabs (Alt+1-9) work in locked mode too.
      xdg.configFile."zellij/config.kdl".text = ''
        default_mode "locked"
        default_shell "nu"
        pane_frames true
        simplified_ui false
        mouse_hover_effects false
        session_serialization false
        show_release_notes false
        show_startup_tips false
        default_layout "default"

        ui {
            pane_frames {
                rounded_corners true
            }
        }

        plugins {
            autolock location="file:~/.config/zellij/plugins/zellij-autolock.wasm" {
                is_enabled true
                triggers "nvim|vim|git|fzf|zoxide|yazi|lazyjj|lazygit|btm|less|man|atuin"
                reaction_seconds "0.3"
                print_to_log false
            }
            // zjstatus is ALSO declared here, not only in the layout, and that is
            // load-bearing rather than tidiness.  A plugin zellij knows about only
            // from a layout never gets an answerable permission prompt: the request
            // is raised against the layout's pane, which for the bar is
            // `size=1 borderless=true`, and there is no way to focus or answer it.
            // The plugin then sits un-granted forever and renders an empty bar while
            // every other signal looks healthy — the layout still lists the pane and
            // the server log still says `Loaded plugin '…/zjstatus.wasm'`.  Loading
            // is not granting.  Declaring it here makes zellij raise the request as a
            // normal floating prompt instead.  Upstream reached the same conclusion:
            // https://github.com/dj95/zjstatus/issues/212
            zjstatus location="file:~/.config/zellij/plugins/zjstatus.wasm"
        }

        load_plugins {
            autolock
            zjstatus
        }

        themes {
            stylix {
                fg "#${c.base05}"
                bg "#${c.base00}"
                black "#${c.base00}"
                red "#${c.base08}"
                green "#${c.base0B}"
                yellow "#${c.base0A}"
                blue "#${c.base0D}"
                magenta "#${c.base0E}"
                cyan "#${c.base0C}"
                white "#${c.base05}"
                orange "#${c.base09}"
            }
        }
        theme "stylix"

        keybinds {
            locked clear-defaults=true {
                // Pane focus and tabs even while nvim/yazi have the keys:
                // neither binds Alt+h/j/k/l, Alt+Tab or Alt+digits.
                bind "Alt h" { MoveFocus "Left"; }
                bind "Alt j" { MoveFocus "Down"; }
                bind "Alt k" { MoveFocus "Up"; }
                bind "Alt l" { MoveFocus "Right"; }
                bind "Alt Tab" { FocusNextPane; }
                bind "Alt 1" { GoToTab 1; }
                bind "Alt 2" { GoToTab 2; }
                bind "Alt 3" { GoToTab 3; }
                bind "Alt 4" { GoToTab 4; }
                bind "Alt 5" { GoToTab 5; }
                bind "Alt 6" { GoToTab 6; }
                bind "Alt 7" { GoToTab 7; }
                bind "Alt 8" { GoToTab 8; }
                bind "Alt 9" { GoToTab 9; }
                bind "Alt g" {
                    MessagePlugin "autolock" { payload "enable"; };
                    SwitchToMode "Normal";
                }
                bind "Alt z" {
                    MessagePlugin "autolock" { payload "disable"; };
                    SwitchToMode "Normal";
                }
            }

            normal clear-defaults=true {
                bind "Alt h" { MoveFocus "Left"; }
                bind "Alt j" { MoveFocus "Down"; }
                bind "Alt k" { MoveFocus "Up"; }
                bind "Alt l" { MoveFocus "Right"; }

                bind "Alt n"         { NewPane "Right"; }
                bind "Alt Shift n"   { NewPane "Down"; }
                bind "Alt x"         { CloseFocus; }
                bind "Alt Shift z"   { ToggleFocusFullscreen; }
                bind "Alt Tab"       { FocusNextPane; }

                bind "Alt e" { Run "nvim" "." { close_on_exit true; direction "Right"; }; }
                bind "Alt f" { Run "yazi"   { close_on_exit true; direction "Right"; }; }
                bind "Alt t" { NewPane "Right"; }

                bind "Alt 1" { GoToTab 1; }
                bind "Alt 2" { GoToTab 2; }
                bind "Alt 3" { GoToTab 3; }
                bind "Alt 4" { GoToTab 4; }
                bind "Alt 5" { GoToTab 5; }
                bind "Alt 6" { GoToTab 6; }
                bind "Alt 7" { GoToTab 7; }
                bind "Alt 8" { GoToTab 8; }
                bind "Alt 9" { GoToTab 9; }

                bind "Alt s" { SwitchToMode "Scroll"; }

                bind "Alt d" { Detach; }
                bind "Alt r" { SwitchToMode "RenameTab"; }

                bind "Enter" {
                    WriteChars "\u{000D}";
                    MessagePlugin "autolock" {};
                }

                bind "Alt g" {
                    MessagePlugin "autolock" { payload "disable"; };
                    SwitchToMode "Locked";
                }
            }

            scroll clear-defaults=true {
                bind "j"      { ScrollDown; }
                bind "k"      { ScrollUp; }
                bind "d"      { HalfPageScrollDown; }
                bind "u"      { HalfPageScrollUp; }
                bind "/"      { SwitchToMode "EnterSearch"; SearchInput 0; }
                bind "e"      { EditScrollback; SwitchToMode "Locked"; }
                bind "Esc"    { SwitchToMode "Normal"; }
                bind "Alt g"  { SwitchToMode "Locked"; }
            }

            entersearch clear-defaults=true {
                bind "Enter"  { SwitchToMode "Search"; }
                bind "Esc"    { SwitchToMode "Scroll"; }
            }

            search clear-defaults=true {
                bind "j"      { ScrollDown; }
                bind "k"      { ScrollUp; }
                bind "n"      { Search "down"; }
                bind "p"      { Search "up"; }
                bind "Esc"    { SwitchToMode "Scroll"; }
                bind "Alt g"  { SwitchToMode "Locked"; }
            }

            renametab clear-defaults=true {
                bind "Enter" { SwitchToMode "Normal"; }
                bind "Esc"   { UndoRenameTab; SwitchToMode "Normal"; }
            }
        }
      '';

      # Zellij plugins
      xdg.configFile."zellij/plugins/zjstatus.wasm".source = zjstatus-wasm;
      xdg.configFile."zellij/plugins/zellij-autolock.wasm".source = zellij-autolock;

      # Pre-grant the plugin permissions, so a cleared cache cannot silently
      # cost us the status bar.
      #
      # All THREE permissions are required, and the set must match what the
      # plugin asks for exactly — zellij compares the cached set against the
      # requested set and treats "close enough" as not granted at all.
      # zjstatus wants RunCommands as well as the two state permissions
      # (it is what backs the `command_*` widgets), so a grant of just
      # Read/ChangeApplicationState looks right, matches nothing, and leaves
      # the bar blank exactly as if no grant existed.  That was verified by
      # granting two, seeing an empty bar, and watching zellij write all
      # three itself once the prompt was answered by hand.
      #
      # `.cache/zellij` is persisted (see the impermanence block above) so
      # this survives a rollback — but it is still cache, and anything that
      # clears it re-arms the trap.  Seeding makes the grants a property of
      # the deploy rather than of a prompt someone has to notice.
      #
      # Append-if-absent, never rewrite: zellij owns this file and rewrites
      # it from its own in-memory state whenever a permission changes.
      home.activation.seedZellijPluginPermissions = lib.hm.dag.entryAfter ["linkGeneration"] ''
        _perms="$HOME/.cache/zellij/permissions.kdl"
        mkdir -p "$HOME/.cache/zellij"
        touch "$_perms"
        for _plugin in zjstatus zellij-autolock; do
          _path="$HOME/.config/zellij/plugins/$_plugin.wasm"
          if ! grep -qF "\"$_path\"" "$_perms"; then
            {
              echo "\"$_path\" {"
              echo "    RunCommands"
              echo "    ChangeApplicationState"
              echo "    ReadApplicationState"
              echo "}"
            } >> "$_perms"
          fi
        done
      '';

      # Zellij layout — zjstatus bar at bottom.
      #
      # The plugin's `location` must match the one in config.kdl's `plugins`
      # block exactly.  zellij keys a permission grant by plugin path, so two
      # spellings of the same file are two plugins as far as the permission
      # cache is concerned, and the bar silently stops rendering.
      xdg.configFile."zellij/layouts/default.kdl".text = ''
        layout {
            default_tab_template {
                children
                pane size=1 borderless=true {
                    plugin location="file:~/.config/zellij/plugins/zjstatus.wasm" {
                        // Palette, declared once.  Everything below refers to
                        // these by name; no hex appears in a format string.
                        color_bg      "#${c.base00}"
                        color_surface "#${c.base03}"
                        color_fg      "#${c.base05}"
                        color_accent  "#${c.base0D}"
                        color_ok      "#${c.base0B}"
                        color_warn    "#${c.base0A}"
                        color_alert   "#${c.base09}"
                        color_rename  "#${c.base0E}"

                        format_left   "{mode}${capsule "$accent" "{session}"}"
                        format_center "{tabs}"
                        format_right  "${capsule "$surface" "{datetime}"}"
                        format_space  "#[bg=$bg]"

                        // Must stay "false" while default_shell is nu.
                        // With one pane, "true" makes zjstatus drop the pane
                        // frame; the pane gains those rows/columns, nushell
                        // redraws its prompt on the resize, the redraw comes
                        // back as a pane update, and zjstatus toggles the
                        // frame again — an unbounded loop that pins the
                        // zellij server at >120% CPU, resizes the pane
                        // arrhythmically and starves input, so not even
                        // Alt+g gets through. Neither half does this alone:
                        // nu without zjstatus and zsh with it both idle at
                        // ~2%; nu + zjstatus + "true" measured 123%.
                        // Upstream has the same report, on a different OS
                        // and shell: dj95/zjstatus#258.
                        hide_frame_for_single_pane "false"
                        border_enabled "false"

                        mode_normal       "${capsule "$accent" "NORMAL"}"
                        mode_locked       "${capsule "$ok" "LOCKED"}"
                        mode_scroll       "${capsule "$warn" "SCROLL"}"
                        mode_search       "${capsule "$alert" "SEARCH"}"
                        mode_enter_search "${capsule "$alert" "SEARCH"}"
                        mode_rename_tab   "${capsule "$rename" "RENAME"}"

                        tab_normal "${capsule "$surface" "{index}  {name}"}"
                        tab_active "${capsule "$accent" "{index}  {name}"}"

                        datetime "{format}"
                        datetime_format "%H:%M"
                        datetime_timezone "Europe/Berlin"
                    }
                }
            }
        }
      '';

      # scdaemon.conf — force scdaemon to use pcscd instead of its built-in CCID driver.
      # Without disable-ccid, scdaemon tries direct libusb/CCID access first and races
      # or conflicts with pcscd, producing "No such device" even when the YubiKey is present.
      home.file.".gnupg/scdaemon.conf" = {
        force = true; # overwrite if a manual file exists from a previous workaround
        text = "disable-ccid\n";
      };

      # Seed the sops/age YubiKey identity stub into keys.txt on first login, so a new
      # machine can decrypt clan vars without the manual `age-plugin-yubikey --identity
      # >> ~/.config/sops/age/keys.txt` step (see docs/guides/yubikey.md). The stub is
      # NOT the private key — it never leaves the hardware token, it's just a serial+slot
      # reference telling age-plugin-yubikey which card to talk to, so decryption still
      # requires the physical YubiKey, PIN, and a touch. Same trust level as the
      # age1yubikey1... recipient already committed in sops/users/lgo/key.json.
      #
      # This is append-if-missing, NOT a `home.file` overwrite: keys.txt on miralda also
      # carries lgo's plain (non-hardware) recovery age key, whose private key material is
      # genuinely secret and must never be templated into a Nix store path. A static
      # `home.file` would replace the whole file on every activation and silently destroy
      # that line. Regenerate the stub with `age-plugin-yubikey --identity` if the PIV
      # slot is ever reprovisioned, and update the block below to match.
      home.activation.seedYubikeyAgeIdentity = lib.hm.dag.entryAfter ["linkGeneration"] ''
        _keys="$HOME/.config/sops/age/keys.txt"
        _stub="AGE-PLUGIN-YUBIKEY-1TVCZWQVZPWKDMTQDQ0P3V"
        mkdir -p "$HOME/.config/sops/age"
        touch "$_keys"
        if ! grep -qF "$_stub" "$_keys"; then
          {
            echo "#       Serial: 19345499, Slot: 1"
            echo "#         Name: Clanarchy"
            echo "#      Created: Mon, 11 Aug 2025 20:29:38 +0000"
            echo "#   PIN policy: Once   (A PIN is required once per session, if set)"
            echo "# Touch policy: Cached (A physical touch is required for decryption, and is cached for 15 seconds)"
            echo "#    Recipient: age1yubikey1qw86lycmkeart5sh5mrhrpcr7qwfceemu7aw22veqclmeu3m2wsqwnqw7zg"
            echo "$_stub"
          } >> "$_keys"
        fi
        chmod 600 "$_keys"
      '';

      home.packages =
        [
          fzf-zellij
          # Remote LUKS unlock, also outside the repo: `unlock` (ernst-initrd).
          (import ../../lib/devshell.nix {inherit pkgs;}).unlock

          # Cursor themes to try in the Noctalia cursor plugin (preview only:
          # its Apply cannot write the Nix-built Umbriel config). To keep one,
          # set stylix.cursor in the machine's config (modules/stylix-base.nix).
          #   BreezeX-RosePine-Linux, BreezeX-RosePineDawn-Linux
          #   Bibata-Modern-Classic / -Ice / -Amber, Bibata-Original-*
          #   phinger-cursors-dark / -light
          #   catppuccin-mocha-dark-cursors
          #   capitaine-cursors / capitaine-cursors-white
          pkgs.rose-pine-cursor
          pkgs.bibata-cursors
          pkgs.phinger-cursors
          pkgs.catppuccin-cursors.mochaDark
          pkgs.capitaine-cursors

          # Terminal Navidrome client. Config is NOT managed here: the Subsonic
          # protocol needs the password itself (it builds a fresh salted token
          # per request, so a token cannot substitute), and that belongs in a
          # hand-written ~/.config/sonic-tui/config.yaml — which is inside
          # lgo's persist set, so it survives rollback. See docs/guides/navidrome-clients.md.
          # OFF while codeberg.org is down (504 since 2026-12-07); restore with
          # the input in flake.nix.
          # inputs.sonic-tui.packages.${pkgs.stdenv.hostPlatform.system}.default
        ]
        ++ (with pkgs; [
          # Terminal + shell tools
          zellij # terminal multiplexer
          # jj itself is NOT listed here: programs.jujutsu above already puts it
          # on PATH, and listing it again just duplicates the entry.
          lazyjj # jj TUI — g in yazi
          lazygit # git TUI — kept as the git-side escape hatch, now unbound

          # GPG / YubiKey
          gnupg
          yubikey-manager
          yubikey-personalization
          yubioath-flutter
          pcsc-tools

          # Age / clan secret management
          age
          ssh-to-age
          age-plugin-yubikey

          # Clan management
          inputs.clan-core.packages.${pkgs.stdenv.hostPlatform.system}.clan-cli
        ]);
    };
  };
}
