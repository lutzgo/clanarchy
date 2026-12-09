# Registry of each HAOS instance's host-global names (interfaces, MACs, legs), so the
# assertions in machines/ernst/networking.nix see them next to the containers'.
# Imported by path from ./host.nix, so two instances declare the option once.
{lib, ...}: {
  options.clanarchy.haos.instances = lib.mkOption {
    internal = true;
    default = {};
    description = "Per-instance facts published for host-wide assertions. Written by @clanarchy/haos, not by hand.";
    type = lib.types.attrsOf (lib.types.submodule {
      options = {
        taps = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "Every tap name the instance creates.";
        };
        hostAddresses6 = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "Host ends of the instance's point-to-point legs.";
        };
        macs = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          description = "Guest MAC per VLAN (as a string, e.g. \"90\"), for bridged NICs only.";
        };
        hugepages = lib.mkOption {
          type = lib.types.bool;
          description = "Whether the instance reserves hugepages; at most one per machine may.";
        };
      };
    });
  };
}
