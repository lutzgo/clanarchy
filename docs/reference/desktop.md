# Desktop

!!! warning "Auto-generated"
    Do not edit by hand — regenerate with `gendocs` in the devShell.

Desktop environment modules (Niri, GNOME, KDE). Enable exactly the one that applies to the machine.

| Option | Type | Description |
|--------|------|-------------|
| `clanarchy.desktop.greeter` | `one of "noctalia", "none"` | The greeter. "noctalia" is noctalia-greeter under greetd: its own small compositor, appearance synced from the user's Noctalia shell (and so from Stylix) — see modules/desktop/noctalia-hm.nix. "none" leaves the display manager to something else (birte: Jovian's SDDM).  regreet was the fleet greeter until 2026-12.  |
| `clanarchy.desktop.networkManagerOwnsLinks` | `boolean` | Mark every physical ethernet/wlan link Unmanaged for systemd-networkd, leaving it to NetworkManager (the `05-networkmanager-owned` rule below).  Right for the laptops. Wrong for a machine whose links networkd owns — ernst, which gets this module through the HTPC role's desktop arm and would drop off the network at boot. That role sets it false.  |
| `clanarchy.desktop.umbriel.autotile.enable` | `boolean` | Whether to enable umbriel-autotile on every scrolling workspace: a lone window takes the full width, the second makes both half-width (modules/desktop/umbriel/ assist.py). On for the keyboard flavour and the mouse flavour's workspace 9; the touch flavour is full width anyway. |
| `clanarchy.desktop.umbriel.blur.noise` | `floating point number` | Film grain mixed into the blurred backdrop, 0.0 to 1.0. |
| `clanarchy.desktop.umbriel.blur.passes` | `integer between 1 and 10 (both inclusive)` | Number of blur passes behind translucent windows and Noctalia surfaces. |
| `clanarchy.desktop.umbriel.blur.saturation` | `floating point number` | Saturation of the blurred backdrop; above 1.0 compensates for the wash-out of averaging. |
| `clanarchy.desktop.umbriel.cornerRadius` | `unsigned integer, meaning >=0` | Rounded-corner radius for windows, in logical pixels. 0 gives square corners. |
| `clanarchy.desktop.umbriel.display.scale` | `floating point number` | Output scale factor for the primary display (eDP-1). |
| `clanarchy.desktop.umbriel.enable` | `boolean` | Whether to enable the Umbriel Wayland compositor with the Noctalia shell. |
| `clanarchy.desktop.umbriel.flavour` | `one of "keyboard", "mouse", "touch"` | How the desktop is driven. `keyboard`: scrolling columns and niri's binds, no dock. `mouse`: floating windows that open maximized, title bars, a dock on an empty workspace, workspace 9 tiling adaptively. `touch`: every window full-screen, dock and bar on an empty workspace, touchscreen edge swipes. See the header of modules/desktop/umbriel.nix.  |
| `clanarchy.desktop.umbriel.fprintd.enable` | `boolean` | Whether to enable fingerprint authentication via fprintd (login, greeter, sudo, lock screen). |
| `clanarchy.desktop.umbriel.gaps` | `unsigned integer, meaning >=0` | Gap between windows, and between windows and the screen edge, in logical pixels. |
| `clanarchy.desktop.umbriel.input.pointerSpeed` | `floating point number` | Touchpad and mouse sensitivity, -1.0 to 1.0 (libinput's acceleration speed). 0.0 is libinput's neutral baseline. |
| `clanarchy.desktop.umbriel.keepassxc.enable` | `boolean` | Whether to enable KeePassXC, started minimized with the session. |
| `clanarchy.desktop.umbriel.lgoLook` | `boolean` | Whether to enable lgo's look: the base09 accent in Noctalia's Stylix palette and ghostty beside foot. Set by modules/desktop/look-lgo.nix, on the machines whose screens he set up (miralda, jens, birte, ernst). |
| `clanarchy.desktop.umbriel.nextcloud.enable` | `boolean` | Whether to enable the Nextcloud desktop sync client, started with the session. |
| `clanarchy.desktop.umbriel.opacity.extraOpaqueApps` | `list of string` | app-id regexes appended to `opaqueApps`. |
| `clanarchy.desktop.umbriel.opacity.focused` | `floating point number` | Opacity of the focused window. |
| `clanarchy.desktop.umbriel.opacity.opaqueApps` | `list of string` | app-id regexes held at full opacity while focused — apps that draw their own canvas and become unreadable when translucent. Check an app's id with `umbriel windows`. Setting this replaces the list; use `extraOpaqueApps` to add to it. |
| `clanarchy.desktop.umbriel.opacity.terminal` | `floating point number` | Opacity of a focused foot terminal, overriding `focused` for it alone. |
| `clanarchy.desktop.umbriel.opacity.unfocused` | `floating point number` | Opacity of unfocused windows. The gap between this and `focused` is the inactive dim; equal values remove it. |
| `clanarchy.desktop.umbriel.outputs` | `attribute set of attribute set of anything` | Extra `[output.<name>]` tables for Umbriel's config, beside the eDP-1 one built from `display.scale`. Names as `umbriel outputs` prints them.  |
| `clanarchy.desktop.umbriel.remoteInput.enable` | `boolean` | Whether to enable a RemoteDesktop portal backend on /dev/uinput, so Valent's (KDE Connect's) "Remote input" from a phone works. Umbriel's own portal has no RemoteDesktop; see modules/desktop/umbriel/portal-uinput.py. |
| `clanarchy.desktop.umbriel.shadow.color` | `string` | Shadow colour as #RRGGBBAA; the alpha is its strength. |
| `clanarchy.desktop.umbriel.shadow.enable` | `boolean` | Whether to enable drop shadows behind windows. |
| `clanarchy.desktop.umbriel.shadow.softness` | `unsigned integer, meaning >=0` | Blur radius of the shadow, in logical pixels. |
| `clanarchy.iconTheme.name` | `string` | GTK icon theme name applied to all graphical users. Must match the Name field in the theme package's index.theme.  |
| `clanarchy.iconTheme.package` | `package` | Icon theme package.  The default builds a Stylix-recolored Papirus-Dark: folder icons are tinted with the Stylix base0D accent color. Set to pkgs.papirus-icon-theme (and name to "Papirus-Dark") to opt out of the color customization.  |
