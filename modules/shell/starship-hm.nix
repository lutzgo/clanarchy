# Starship for a home-manager user: the shared layout in ./starship.toml.
# stylix's starship target merges its palette into these settings.
{lib, ...}: {
  programs.starship = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
    enableNushellIntegration = true;
    settings = lib.importTOML ./starship.toml;
  };
}
