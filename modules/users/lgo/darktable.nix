# lgo's darktable settings and styles, the same on every machine that has
# darktable (clanarchy.apps.graphics.power: miralda, jens).
#
# What is NOT here, on purpose: library.db and data.db. They are SQLite
# databases that darktable holds open, so they stay per machine and nothing
# syncs them. The edits travel as the XMP sidecars next to the raws, and
# run_crawler_on_start below is what makes one machine pick up another's.
{
  config,
  lib,
  osConfig,
  pkgs,
  ...
}: let
  cfg = config.clanarchy.darktable;

  # Film emulation styles (MIT). v0.6.0 is the release lgo's styles came from:
  # MEASURED 2026-12-29, the 51 files in ~/goclan/Hobbys/Fotografie/LUT/
  # t3mujinpack differ from this tag only in the version string inside
  # <description>. master rewrites them onto newer modules (channelmixerrgb),
  # which changes the look, so a bump is a decision and not a routine update.
  # The pin is in ./t3mujinpack.json because ernst's release-watch reads it
  # too, to say what a new release would replace.
  t3mujinpack = pkgs.fetchFromGitHub (lib.importJSON ./t3mujinpack.json);

  # The "Immich" export target: contrib/immich.lua from darktable-org's
  # lua-scripts, pinned in ./darktable-lua-scripts.json, served from the store
  # (nothing under ~/.config/darktable/lua). Two changes to it:
  #  * the API key comes from the clan var (modules/users/lgo.nix), read at
  #    every request, and its preference field is gone, so the key is never
  #    typed into and stored in darktablerc;
  #  * ./darktable-tls.lua runs first: luasec, its HTTPS client, checks
  #    neither the certificate chain nor the host name by default.
  # --replace-fail: a bump that moves either line breaks the build, rather
  # than shipping the stock key handling.
  immich = osConfig.clanarchy.users.lgo.darktableImmich.enable or false;
  immichLuaScripts = let
    src = pkgs.fetchFromGitHub (lib.importJSON ./darktable-lua-scripts.json);
    keyFile = osConfig.clan.core.vars.generators.darktable-immich-key.files.key.path;
  in
    pkgs.runCommand "darktable-lua-scripts-immich" {} ''
      mkdir -p $out/contrib
      cp -r ${src}/lib $out/lib
      install -m 644 ${src}/contrib/immich.lua $out/contrib/immich.lua
      substituteInPlace $out/contrib/immich.lua \
        --replace-fail 'dt.preferences.read("immich","immich_key","string") or ""' \
          '(function() local f = io.open("${keyFile}") if not f then return "" end local k = f:read("l") or "" f:close() return k end)()' \
        --replace-fail 'dt.preferences.register(
         "immich","immich_key","string",
          _("Immich API key"),
          _("A valid Immich API key"),
          "<your api key>")' ""
      ! grep -q immich_key $out/contrib/immich.lua
    '';
  # darktable links lua5_4 (5.4.9); C modules must be built against the same.
  immichLuaEnv = pkgs.lua5_4.withPackages (p: [p.luasocket p.luasec p.lua-cjson]);

  styleFiles =
    map (f: "${t3mujinpack}/${f}")
    (lib.filter (lib.hasSuffix ".dtstyle") (lib.attrNames (builtins.readDir t3mujinpack)))
    # Interpolated, not toString: that gives the path inside the flake source
    # without a store dependency, so the files were only there by accident.
    ++ map (f: "${f}") cfg.extraStyles;

  # Styles live in data.db, not in a file, so they cannot be linked in. This
  # imports every listed style whose name data.db does not have yet. It never
  # updates an existing one: to change a style, give it a new name or delete
  # it in darktable first.
  #
  # Run from ~/.config/darktable/luarc, which the bundled script_manager
  # executes at the end of its own load (GUI only). darktable's own sharedir
  # styles import cannot be used instead: sharedir is resolved from
  # /proc/self/exe, so it would mean rebuilding or re-wrapping darktable.
  luarc = pkgs.writeText "darktable-luarc" (''
      local dt = require "darktable"

      local wanted = {
      ${lib.concatMapStrings (f: "  ${builtins.toJSON f},\n") styleFiles}}

      local function unxml(s)
        return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"')
                 :gsub("&apos;", "'"):gsub("&amp;", "&"))
      end

      local retired = {
      ${lib.concatMapStrings (n: "  [${builtins.toJSON n}] = true,\n") cfg.retiredStyles}}
      local gone = {}
      for _, s in ipairs(dt.styles) do
        if retired[s.name] then table.insert(gone, s) end
      end
      for _, s in ipairs(gone) do
        dt.print_log("clanarchy: deleting retired style " .. s.name)
        s:delete()
      end

      local have = {}
      for _, s in ipairs(dt.styles) do have[s.name] = true end

      local imported = 0
      for _, path in ipairs(wanted) do
        local f = io.open(path, "r")
        if f then
          local name = f:read("a"):match("<name>(.-)</name>")
          f:close()
          if name and not have[unxml(name)] then
            dt.styles.import(path)
            imported = imported + 1
          end
        else
          dt.print_log("clanarchy: style file missing: " .. path)
        end
      end
      if imported > 0 then
        dt.print_log("clanarchy: imported " .. imported .. " style(s)")
      end
    ''
    + lib.optionalString immich ''

      do
        package.path = "${immichLuaScripts}/?.lua;${immichLuaEnv}/share/lua/5.4/?.lua;"
          .. "${immichLuaEnv}/share/lua/5.4/?/init.lua;" .. package.path
        package.cpath = "${immichLuaEnv}/lib/lua/5.4/?.so;" .. package.cpath
        local ok, err = pcall(function()
          ${lib.replaceStrings ["\n"] ["\n    "] (builtins.readFile ./darktable-tls.lua)}
          require "contrib/immich"
        end)
        if not ok then dt.print_log("clanarchy: immich export not loaded: " .. tostring(err)) end
      end
    '');

  toLines = attrs: lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") attrs);
  managedRc = pkgs.writeText "darktablerc-managed" (toLines cfg.settings);
  managedCommon = pkgs.writeText "darktablerc-common-managed" (toLines cfg.commonSettings);
in {
  options.clanarchy.darktable = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = osConfig.clanarchy.apps.graphics.power.enable or false;
      defaultText = lib.literalExpression "osConfig.clanarchy.apps.graphics.power.enable";
      description = "Manage darktable's settings and styles. On wherever darktable is installed.";
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = ''
        Keys written into ~/.config/darktable/darktablerc at every switch and
        boot. Only these keys: every other line stays as darktable wrote it.
        A managed key changed in darktable's preferences is set back at the
        next activation, so change it here.
      '';
    };

    commonSettings = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = ''
        The same, for ~/.config/darktable/darktablerc-common: the settings
        darktable shares across workspaces (theme, fonts, language).
      '';
    };

    extraStyles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [];
      description = ''
        .dtstyle files imported alongside t3mujinpack. lgo's list is every
        file in ./darktable-styles; export one from darktable's styles module
        and commit it there.
      '';
    };

    retiredStyles = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Style names deleted from data.db at start-up. The import above only
        ever adds, so a renamed style would otherwise stay next to its
        successor. Deleting a style does not touch edits made with it.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    clanarchy.darktable.settings =
      {
        # A LUT's path is stored RELATIVE to this folder in the edit, so the
        # tree under it must look the same on every machine: Nextcloud keeps
        # it that way. lgo's LUTs are in t3mujinpack/ and PictureFX/.
        "plugins/darkroom/lut3d/def_path" = "${config.home.homeDirectory}/goclan/Hobbys/Fotografie/LUT";
        # Re-reads XMPs that changed on disk since the last start: the edits
        # made on the other laptop, once Syncthing has brought them over.
        "run_crawler_on_start" = "true";
        # The XMP IS the edit for every other machine. darktable's default,
        # pinned because "never" would silently stop the sync of edits.
        "write_sidecar_files" = "on import";
        # GPU processing. darktable switches this off itself after a start
        # that found no device, so it stays false once the driver is fixed
        # unless it is set here (modules/apps/graphics.nix, Rusticl).
        "opencl" = "true";
        # Tone mapper auto-applied to new edits: filmic, per
        # docs/guides/darktable-workflow.md. 5.6's default is sigmoid.
        "plugins/darkroom/workflow" = "scene-referred (filmic)";
      }
      // lib.optionalAttrs immich {
        "lua/immich/immich_server" = "https://photos.goclan.org";
      };

    # The workflow styles (docs/guides/darktable-workflow.md), rebuilt by
    # ./darktable-styles/generate.py — not hand-edited XML.
    clanarchy.darktable.extraStyles = map (f: ./darktable-styles + "/${f}") (
      lib.filter (lib.hasSuffix ".dtstyle") (lib.attrNames (builtins.readDir ./darktable-styles))
    );
    # Renamed to "workflow|local contrast|diffuse" (2027-01): one name cannot
    # be both a style and a group in darktable's style menu.
    clanarchy.darktable.retiredStyles = ["workflow|local contrast"];

    clanarchy.darktable.commonSettings = {
      "ui_last/theme" = "darktable-elegant-darker";
      "ui/show_welcome_screen" = "FALSE";
    };

    xdg.configFile."darktable/luarc".source = luarc;

    # darktable rewrites both files from memory when it exits, so a write
    # while it runs would be lost: skip and say so, the next switch or boot
    # catches up. Matched on /proc/*/exe because the process is the wrapped
    # binary, and its truncated comm name is not something to rely on.
    home.activation.darktableSettings = lib.hm.dag.entryAfter ["writeBoundary"] ''
      _dt_running=
      for _p in /proc/[0-9]*; do
        case "$(readlink "$_p/exe" 2>/dev/null)" in
          */bin/.darktable-wrapped) _dt_running=1; break ;;
        esac
      done

      _dt_merge() { # <managed key=value file> <target rc>
        _tmp=$(mktemp "$2.XXXXXX")
        if [ -f "$2" ]; then
          ${pkgs.gawk}/bin/awk '
            NR == FNR { i = index($0, "="); want[substr($0, 1, i - 1)] = $0; next }
            { i = index($0, "="); k = substr($0, 1, i - 1) }
            i && (k in want) { print want[k]; done[k] = 1; next }
            { print }
            END { for (k in want) if (!(k in done)) print want[k] }
          ' "$1" "$2" > "$_tmp"
        else
          cat "$1" > "$_tmp"
        fi
        if cmp -s "$_tmp" "$2"; then
          rm -f "$_tmp"
        else
          chmod 644 "$_tmp"
          run mv "$_tmp" "$2"
        fi
      }

      if [ -n "''${DRY_RUN:-}" ]; then
        verboseEcho "darktable: would merge managed keys into darktablerc"
      elif [ -n "$_dt_running" ]; then
        warnEcho "darktable is running: darktablerc left as it is until the next switch or boot"
      else
        run mkdir -p "$HOME/.config/darktable"
        _dt_merge ${managedRc} "$HOME/.config/darktable/darktablerc"
        _dt_merge ${managedCommon} "$HOME/.config/darktable/darktablerc-common"
      fi
    '';
  };
}
