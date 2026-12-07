# The guard for lib/people.nix: only the `admin` role (and the break-glass
# `admin` account) may hold wheel. A "wheel" added by hand anywhere fails
# evaluation here instead of quietly granting sudo and the Nix daemon.
{
  config,
  lib,
  ...
}: let
  people = import ../../lib/people.nix;
  wheel =
    lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser && lib.elem "wheel" u.extraGroups) config.users.users)
    ++ config.users.groups.wheel.members;
  offenders = lib.filter (n: !(people.isAdmin n)) (lib.unique wheel);
in {
  assertions = [
    {
      assertion = offenders == [];
      message = "wheel is for the admin role only (lib/people.nix); not: ${lib.concatStringsSep ", " offenders}";
    }
  ];
}
