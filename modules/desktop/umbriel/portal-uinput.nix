# xdg-desktop-portal-uinput: the RemoteDesktop portal backend in
# portal-uinput.py, packaged as a portal (a .portal file and a D-Bus
# activation file), for xdg.portal.extraPortals.
{
  lib,
  python3,
  libnotify,
  runCommand,
  writeText,
  makeWrapper,
  keyboard ? {
    layout = "us";
    variant = null;
    options = null;
  },
}: let
  python = python3.withPackages (ps: [ps.dbus-next ps.evdev ps.xkbcommon]);
  busName = "org.freedesktop.impl.portal.desktop.uinput";
  portalFile = writeText "uinput.portal" ''
    [portal]
    DBusName=${busName}
    Interfaces=org.freedesktop.impl.portal.RemoteDesktop;
  '';
in
  runCommand "xdg-desktop-portal-uinput" {
    nativeBuildInputs = [makeWrapper];
    meta.mainProgram = "xdg-desktop-portal-uinput";
  } ''
    mkdir -p $out/libexec $out/share/xdg-desktop-portal/portals $out/share/dbus-1/services
    makeWrapper ${python}/bin/python3 $out/libexec/xdg-desktop-portal-uinput \
      --add-flags ${./portal-uinput.py} \
      --prefix PATH : ${lib.makeBinPath [libnotify]} \
      --set PORTAL_UINPUT_XKB_LAYOUT ${lib.escapeShellArg keyboard.layout} \
      ${lib.optionalString (keyboard.variant != null) "--set PORTAL_UINPUT_XKB_VARIANT ${lib.escapeShellArg keyboard.variant}"} \
      ${lib.optionalString (keyboard.options != null) "--set PORTAL_UINPUT_XKB_OPTIONS ${lib.escapeShellArg keyboard.options}"}
    cp ${portalFile} $out/share/xdg-desktop-portal/portals/uinput.portal
    cat > $out/share/dbus-1/services/${busName}.service <<EOF
    [D-BUS Service]
    Name=${busName}
    Exec=$out/libexec/xdg-desktop-portal-uinput
    EOF

    # Fail the build, not the session, if the keymap cannot be compiled or
    # the imports are broken.
    $out/libexec/xdg-desktop-portal-uinput --keysym a at A > keysyms
    grep -q "^at " keysyms
  ''
