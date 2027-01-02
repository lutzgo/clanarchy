# Apps

!!! warning "Auto-generated"
    Do not edit by hand — regenerate with `gendocs` in the devShell.

Optional application bundles, and the per-machine service options that go with them. Enable the sets that apply to a machine.

| Option | Type | Description |
|--------|------|-------------|
| `clanarchy.apps.communication.enable` | `boolean` | Whether to enable communication and connectivity apps (Signal, Anytype, Valent/KDE Connect). |
| `clanarchy.apps.containers.enable` | `boolean` | Whether to enable container runtime (Podman with Docker compatibility + docker-compose). |
| `clanarchy.apps.desktopTools.enable` | `boolean` | Whether to enable desktop utility apps (terminal, fastfetch, document tools, color calibration, LibreOffice, Collabora Office, Xournal++). |
| `clanarchy.apps.emulation.switch.enable` | `boolean` | Whether to enable Nintendo Switch emulation (Eden). |
| `clanarchy.apps.flatpak.enable` | `boolean` | Whether to enable Flatpak sandbox with Flathub remote. |
| `clanarchy.apps.gnomeCoreApps.enable` | `boolean` | Whether to enable GNOME core apps (text editor, calculator, software center). |
| `clanarchy.apps.graphics.power.enable` | `boolean` | Whether to enable professional graphics tools (darktable, Krita, color calibration). |
| `clanarchy.apps.graphics.simple.enable` | `boolean` | Whether to enable image editing (GIMP, Inkscape, image viewer). |
| `clanarchy.apps.media.enable` | `boolean` | Whether to enable media apps (OBS Studio, VLC, calibre). |
| `clanarchy.apps.subsonic.enable` | `boolean` | Whether to enable Supersonic, a desktop Navidrome/Subsonic client. |
| `clanarchy.apps.subsonic.package` | `package` | Which Supersonic build to install.  The default is the only one: Fyne's native Wayland support was folded into the main package and `supersonic-wayland` was removed from nixpkgs (evaluating it now throws).  The option stays for pinning a different build.  |
| `clanarchy.apps.valent.enable` | `boolean` | Whether to enable Valent, the KDE Connect protocol daemon, as a single systemd-managed instance. |
