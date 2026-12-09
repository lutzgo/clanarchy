# @clanarchy/haos: Home Assistant OS as a KVM guest. One role, `host`; everything that
# differs per machine is a setting in clan.nix. The repo owns the VM's shell, HAOS owns
# what is inside it. Design: ./haos.md.
{lib, ...}: {
  _class = "clan.service";
  manifest.name = "@clanarchy/haos";
  manifest.description = "Home Assistant OS (Supervisor, add-ons) in a declaratively-shelled KVM guest.";
  manifest.readme = builtins.readFile ./haos.md;

  roles.host = import ./haos/host.nix {inherit lib;};
}
