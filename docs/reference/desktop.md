# Desktop

!!! warning "Auto-generated"
    Do not edit by hand — regenerate with `gendocs` in the devShell.

The desktop: Umbriel (with Noctalia), its greeter, the Steam session, and the couch shells (Plasma Bigscreen, Kodi). Each is enabled per machine.

| Option | Type | Description |
|--------|------|-------------|
| `clanarchy.desktop.gamescope.enable` | `boolean` | Whether to enable Steam (with Proton-GE), and Steam Big Picture under gamescope as a session. |
| `clanarchy.desktop.gamescope.libraryRoot` | `null or string` | Each user's Steam library lives in `<libraryRoot>/<user>`, linked to `~/.local/share/Steam` by a tmpfiles `L+` rule — on the btrfs `@games` subvolume (or a dataset), outside the rollback path and outside the impermanence bind-mounts (docs/architecture/decisions.md, "Game libraries sit outside the rollback path"). Null leaves the library to the machine (birte: one library on `/games`, shared with RetroDECK).  |
| `clanarchy.desktop.gamescope.session.desktopSwitch.enable` | `boolean` | A `steamos-session-select` that ends the session, so Steam's "Switch to Desktop" returns to the greeter. Off where something else provides that command (the couch role on ernst, Jovian on birte).  |
| `clanarchy.desktop.gamescope.session.enable` | `boolean` | nixpkgs' gamescope Steam session (`programs.steam.gamescopeSession`): a "Steam" entry at the greeter, and `steam-gamescope` for the couch switcher. Off on birte, whose Gaming Mode is Jovian's.  |
| `clanarchy.desktop.gamescope.users` | `null or (list of string)` | Who plays: their `.steam` is persisted and their library is placed under `libraryRoot`. Null means every normal user of the machine.  |
| `clanarchy.desktop.greeter.enable` | `boolean` | Whether to enable noctalia-greeter under greetd: its own small compositor, appearance synced from the users' Noctalia shells (and so from Stylix) — see modules/desktop/noctalia-hm.nix. regreet was the fleet greeter until 2026-12. |
| `clanarchy.desktop.networkManagerOwnsLinks` | `boolean` | Mark every physical ethernet/wlan link Unmanaged for systemd-networkd, leaving it to NetworkManager (the `05-networkmanager-owned` rule below).  Right for the laptops. Wrong for a machine whose links networkd owns — ernst, which gets this module through the HTPC role's desktop arm and would drop off the network at boot. That role sets it false.  |
| `clanarchy.desktop.umbriel.display.scale` | `floating point number` | Output scale factor for the primary display (eDP-1). |
| `clanarchy.desktop.umbriel.enable` | `boolean` | Whether to enable the Umbriel Wayland compositor with the Noctalia shell. |
| `clanarchy.desktop.umbriel.fprintd.enable` | `boolean` | Whether to enable fingerprint authentication via fprintd (login, greeter, sudo, lock screen). |
| `clanarchy.desktop.umbriel.input.pointerSpeed` | `floating point number` | Touchpad and mouse sensitivity, -1.0 to 1.0 (libinput's acceleration speed). 0.0 is libinput's neutral baseline. |
| `clanarchy.desktop.umbriel.outputs` | `attribute set of attribute set of anything` | Extra `[output.<name>]` tables for Umbriel's config, beside the eDP-1 one built from `display.scale`. Names as `umbriel outputs` prints them.  |
| `clanarchy.desktop.umbriel.remoteInput.enable` | `boolean` | Whether to enable a RemoteDesktop portal backend on /dev/uinput, so Valent's (KDE Connect's) "Remote input" from a phone works. Umbriel's own portal has no RemoteDesktop; see modules/desktop/umbriel/portal-uinput.py. |
| `clanarchy.desktop.umbriel.virtualCamera.enable` | `boolean` | Whether to enable the v4l2loopback virtual camera behind OBS's "Start Virtual Camera". |
| `clanarchy.iconTheme.name` | `string` | GTK icon theme name applied to all graphical users. Must match the Name field in the theme package's index.theme.  |
| `clanarchy.iconTheme.package` | `package` | Icon theme package.  The default builds a Stylix-recolored Papirus-Dark: folder icons are tinted with the Stylix base0D accent color. Set to pkgs.papirus-icon-theme (and name to "Papirus-Dark") to opt out of the color customization.  |
