{lib, ...}:
# @clanarchy/software: browser and email application profiles. Roles can be combined;
# each has a `user` setting for the Home Manager user that gets the configuration.
# Browsers: librewolf firefox chromium chrome edge. Email: thunderbird geary.
{
  _class = "clan.service";
  manifest.name = "@clanarchy/software";
  manifest.description = "Browser and email application profiles (librewolf, firefox, chromium, chrome, edge, thunderbird, geary).";
  manifest.readme = builtins.readFile ./software.md;

  # ═══════════════════════════════════════════════════════════════════════════
  # BROWSER ROLES
  # ═══════════════════════════════════════════════════════════════════════════

  # LibreWolf: system package, privacy overrides, KeePassXC manifest, extensions by policy.
  # Configured through home.file, not `programs.librewolf`: the HM module would own the same
  # overrides file and install a second wrapped LibreWolf.
  roles.librewolf = {
    description = "LibreWolf browser: system package, privacy overrides, KeePassXC native messaging, policy-installed extensions.";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to configure LibreWolf for.";
    };

    # Extensions as an ExtensionSettings policy. Machine-wide: a policy lives in the wrapped
    # package.
    interface.options.extensions = lib.mkOption {
      default = [];
      description = ''
        Extensions to install into LibreWolf via an `ExtensionSettings`
        enterprise policy.  Empty (the default) changes nothing.

        WHY A POLICY AND NOT `nixExtensions`.  nixpkgs' `wrapFirefox` has a
        `nixExtensions` argument that store-pins the .xpi, which would be
        strictly better — except that it also emits
        `ExtensionSettings."*".installation_mode = "blocked"` with the message
        "You can't have manual extension mixed with nix extensions".  On these
        machines uBlock Origin, KeePassXC-Browser and Vimium are installed BY
        HAND in LibreWolf, so that setting would uninstall the browser's
        existing extensions as a side effect of adding one.

        WHY THIS MERGES CLEANLY.  LibreWolf ships its own
        distribution/policies.json containing an `ExtensionSettings` block —
        a `"*"` rule set to `allowed`, a `normal_installed` entry for uBlock
        Origin, and blocks on Mozilla's bundled search engines.  `wrapFirefox`
        combines that file with the policies generated from `extraPolicies`
        using `jq -s '.[0] * .[1]'`, a DEEP merge, so entries added here land
        beside LibreWolf's own rather than replacing them.

        WHY NOT /etc/librewolf/policies/policies.json, which looks simpler: a
        policy file in /etc REPLACES the distribution one instead of merging
        with it, so it would silently discard LibreWolf's entire shipped policy
        set — telemetry blocks, search-engine removals and all.

        WHAT IT COSTS.  `installUrl` is fetched at first launch rather than
        pinned in the store, so this is declarative in the sense the Chromium
        External Extensions mechanism is, not in the sense the Firefox NUR
        packages are.  Point `installUrl` at a `file://` path under a
        NUR-fetched .xpi if that ever matters more than the convenience.
      '';
      type = lib.types.listOf (lib.types.submodule {
        options = {
          id = lib.mkOption {
            type = lib.types.str;
            example = "floccus@handmadeideas.org";
            description = ''
              The WebExtension ID from the add-on's manifest — NOT the AMO slug
              and not a Chrome Web Store ID.  A wrong value here installs
              nothing and reports nothing; `about:debugging` on an installed
              copy is where to read the real one.
            '';
          };
          installUrl = lib.mkOption {
            type = lib.types.str;
            example = "https://addons.mozilla.org/firefox/downloads/latest/floccus@handmadeideas.org/latest.xpi";
            description = ''
              Where the .xpi comes from.  AMO's `latest` URL is the same form
              LibreWolf itself uses for uBlock Origin, and it follows upstream
              releases; a `file://` path into the Nix store pins it instead.
            '';
          };
        };
      });
    };

    perInstance = {settings, ...}: {
      nixosModule = {
        pkgs,
        lib,
        ...
      }: let
        # The NixOS-level keepassxc path, captured for the HM module.
        keepassxcProxy = "${pkgs.keepassxc}/bin/keepassxc-proxy";

        # `.override` on the wrapper: policies are a property of the wrapper.
        librewolfPackage =
          if settings.extensions == []
          then pkgs.librewolf
          else
            pkgs.librewolf.override {
              extraPolicies.ExtensionSettings = lib.listToAttrs (map (e: {
                  name = e.id;
                  value = {
                    installation_mode = "normal_installed";
                    install_url = e.installUrl;
                  };
                })
                settings.extensions);
            };
      in {
        environment.systemPackages = [librewolfPackage pkgs.keepassxc];

        home-manager.users.${settings.user} = {...}: {
          # ── Privacy overrides ────────────────────────────────────────
          # Evaluated after LibreWolf's built-in defaults (librewolf.cfg).
          # Mirrors the configuration used on miralda (modules/users/lgo/browsers.nix).
          home.file.".librewolf/librewolf.overrides.cfg".text = ''
            // librewolf.overrides.cfg — evaluated after LibreWolf's built-in defaults.

            // ── Mozilla push WebSocket ────────────────────────────────────
            // Resolves to Google Cloud infrastructure on startup (port 443,
            // push.services.mozilla.com).  Disabling it also disables Web Push
            // notifications; re-enable per-origin via site permissions if needed.
            user_pref("dom.push.connection.enabled", false);
            user_pref("dom.push.enabled", false);

            // ── Telemetry hardening ───────────────────────────────────────
            user_pref("toolkit.telemetry.enabled", false);
            user_pref("toolkit.telemetry.unified", false);
            user_pref("datareporting.healthreport.uploadEnabled", false);
            user_pref("datareporting.policy.dataSubmissionEnabled", false);
            user_pref("app.shield.optoutstudies.enabled", false);
            user_pref("app.normandy.enabled", false);
            user_pref("browser.newtabpage.activity-stream.feeds.telemetry", false);
            user_pref("browser.newtabpage.activity-stream.telemetry", false);
            user_pref("browser.ping-centre.telemetry", false);
            user_pref("breakpad.reportURL", "");
          '';

          # ── KeePassXC native-messaging manifest ───────────────────────
          # Firefox-based browsers use "allowed_extensions" with the WebExtension
          # ID (not the Chrome-style "allowed_origins" with chrome-extension://).
          home.file.".librewolf/native-messaging-hosts/org.keepassxc.keepassxc_browser.json".text = builtins.toJSON {
            name = "org.keepassxc.keepassxc_browser";
            description = "KeePassXC integration with native messaging";
            path = keepassxcProxy;
            type = "stdio";
            allowed_extensions = ["keepassxc-browser@keepassxc.org"];
          };
        };
      };
    };
  };

  # Firefox: enables it and wires the HM module. Profiles and Stylix targets stay in the
  # per-machine config.
  roles.firefox = {
    description = "Firefox browser; profile setup and Stylix theming left to per-machine config.";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to enable Firefox for.";
    };

    perInstance = {settings, ...}: {
      nixosModule = {...}: {
        home-manager.users.${settings.user} = {...}: {
          programs.firefox = {
            enable = true;
            # Explicit path silences the stateVersion < 26.05 migration warning.
            configPath = ".mozilla/firefox";
          };
        };
      };
    };
  };

  # ungoogled-chromium. Privacy flags are baked in by lib/overlays.nix.
  roles.chromium = {
    description = "ungoogled-chromium (privacy-hardened Chromium; flags via clan.nix overlay).";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to configure Chromium for (reserved for future use).";
    };
    interface.options.webrtcDirectSites = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["https://10.0.10.20"];
      description = ''
        Origins exempt from the WebRtcIPHandlingPolicy below: WebRTC may use
        every interface there. For LAN appliances that stream video over
        WebRTC, such as an IP KVM, which get nothing through a relay.
      '';
    };

    perInstance = {settings, ...}: {
      nixosModule = {pkgs, ...}: {
        environment.systemPackages = [pkgs.ungoogled-chromium];

        # Chromium managed policies — must be root-owned (/etc/); home.file paths
        # are silently rejected as mandatory policies even if the dir exists.
        environment.etc."chromium/policies/managed/privacy.json".text = builtins.toJSON {
          # ── Telemetry and account features ──────────────────────────
          MetricsReportingEnabled = false;
          SafeBrowsingEnabled = false; # deprecated in 130+
          SafeBrowsingProtectionLevel = 0; # 0 = disabled
          PasswordManagerEnabled = false;
          AutofillAddressEnabled = false;
          AutofillCreditCardEnabled = false;
          UserFeedbackAllowed = false;
          UrlKeyedAnonymizedDataCollectionEnabled = false;

          # ── Privacy Sandbox ──────────────────────────────────────────
          PrivacySandboxAdMeasurementEnabled = false;
          PrivacySandboxAdTopicsEnabled = false;
          PrivacySandboxSiteEnabledAdsEnabled = false;

          # ── Cookies ──────────────────────────────────────────────────
          BlockThirdPartyCookies = true; # deprecated 130+, harmless
          DefaultCookiesSetting = 1; # 1 = allow first-party

          # ── Network leaks ────────────────────────────────────────────
          WebRtcIPHandlingPolicy = "disable_non_proxied_udp";
          # disable_non_proxied_udp leaves WebRTC only TCP relays. A LAN
          # appliance then streams nothing: the GL.iNet KVM's video showed
          # "Relay, 0 kbps", a black page, while ernst drove its HDMI fine
          # (2026-12-25). First match wins; other sites keep the policy above.
          WebRtcIPHandlingUrl =
            map (url: {
              inherit url;
              handling = "default";
            })
            settings.webrtcDirectSites;
          NetworkPredictionOptions = 2; # 2 = disabled
          SearchSuggestEnabled = false;

          # "automatic": DNS goes through systemd-resolved, so internal names (*.skynet.lan)
          # resolve. "secure" with a public DoH template bypasses it.
          DnsOverHttpsMode = "automatic";

          # ── Permission defaults (2 = block) ─────────────────────────
          DefaultGeolocationSetting = 2;
          DefaultNotificationsSetting = 2;
          DefaultCameraSetting = 2;
          DefaultMicrophoneSetting = 2;
          DefaultPopupsSetting = 2;
          DefaultSensorsSetting = 2;
          DefaultSerialSetting = 2;
          DefaultHidSetting = 2;
          DefaultBluetoothSetting = 2;
          DefaultFileSystemReadGuardSetting = 2;
          DefaultFileSystemWriteGuardSetting = 2;

          # ── JavaScript JIT ───────────────────────────────────────────
          DefaultJavaScriptJitSetting = 2; # 2 = block globally
          JavaScriptJitAllowedForSites = [];

          # ── Search engines ───────────────────────────────────────────
          DefaultSearchProviderEnabled = true;
          DefaultSearchProviderName = "DuckDuckGo";
          DefaultSearchProviderSearchURL = "https://duckduckgo.com/?q={searchTerms}";
          DefaultSearchProviderSuggestURL = "https://duckduckgo.com/ac/?q={searchTerms}&type=list";
          # ManagedSearchEngines: Chrome 116+. nixpkgs 25.11 = Chromium 131+.
          ManagedSearchEngines = [
            {
              name = "Startpage";
              keyword = "sp";
              url = "https://www.startpage.com/search?q={searchTerms}";
            }
          ];
        };
      };
    };
  };

  # ── Google Chrome ─────────────────────────────────────────────────────────
  # Unfree package.  Intended for work / DRM / SSO fallback only.
  # KeePassXC native-messaging is wired for convenience.
  roles.chrome = {
    description = "Google Chrome (unfree) for work, DRM, and SSO fallback.";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to install the KeePassXC native-messaging manifest for Chrome.";
    };

    perInstance = {settings, ...}: {
      nixosModule = {pkgs, ...}: let
        keepassxcProxy = "${pkgs.keepassxc}/bin/keepassxc-proxy";
      in {
        environment.systemPackages = [pkgs.google-chrome pkgs.keepassxc];

        home-manager.users.${settings.user} = {...}: {
          # Chrome / Chromium manifest format: allowed_origins with chrome-extension:// scheme.
          home.file.".config/google-chrome/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json".text = builtins.toJSON {
            name = "org.keepassxc.keepassxc_browser";
            description = "KeePassXC integration with native messaging";
            path = keepassxcProxy;
            type = "stdio";
            allowed_origins = ["chrome-extension://oboonakemofpalcgghocfoadofidjkkk/"];
          };
        };
      };
    };
  };

  # ── Microsoft Edge ────────────────────────────────────────────────────────
  # Unfree package.  No additional configuration applied.
  roles.edge = {
    description = "Microsoft Edge (unfree).";
    perInstance = {...}: {
      nixosModule = {pkgs, ...}: {
        environment.systemPackages = [pkgs.microsoft-edge];
      };
    };
  };

  # ═══════════════════════════════════════════════════════════════════════════
  # EMAIL ROLES
  # ═══════════════════════════════════════════════════════════════════════════

  # ── Thunderbird ───────────────────────────────────────────────────────────
  roles.thunderbird = {
    description = "Mozilla Thunderbird email client.";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to install Thunderbird for.";
    };

    perInstance = {settings, ...}: {
      nixosModule = {pkgs, ...}: {
        home-manager.users.${settings.user} = {...}: {
          home.packages = [pkgs.thunderbird];
        };
      };
    };
  };

  # ── Geary ─────────────────────────────────────────────────────────────────
  roles.geary = {
    description = "GNOME Geary email client.";
    interface.options.user = lib.mkOption {
      type = lib.types.str;
      default = "sabine";
      description = "Home Manager user to install Geary for.";
    };

    perInstance = {settings, ...}: {
      nixosModule = {pkgs, ...}: {
        home-manager.users.${settings.user} = {...}: {
          home.packages = [pkgs.geary];
        };
      };
    };
  };
}
