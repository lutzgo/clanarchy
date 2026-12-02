# lgo's look — an accent-coloured glow instead of a drop shadow (the palette's
# base0D at alpha 0x50, no offset), no border, stronger blur, 10px corners,
# translucent windows — and the base09 accent in Noctalia (`lgoLook`).
#
# ONE COPY for the machines whose screens lgo set up: miralda and jens (lgo),
# birte (deck) and ernst's TV desktop (go). A machine adds to it in its own
# config (jens: smaller gaps for the 12" panel). It was niri-look.nix until
# Umbriel replaced niri (2026-12); the values are unchanged.
#
# NixOS-level, because these are clanarchy.desktop.umbriel options; `config`
# is taken for the Stylix palette (config.lib.stylix.colors).
{config, ...}: {
  clanarchy.desktop.umbriel = {
    lgoLook = true;
    shadow = {
      enable = true;
      softness = 15;
      color = "#${config.lib.stylix.colors.base0D}50";
    };
    blur = {
      passes = 5;
      noise = 0.0;
      saturation = 1.5;
    };
    cornerRadius = 10;
    opacity = {
      focused = 0.75;
      unfocused = 0.65;
      terminal = 0.75;
    };
  };
}
