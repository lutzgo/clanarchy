# Machine-composition helpers: the `inputs` module arg and the shared module lists.
{inputs}: rec {
  # `inputs` as a module arg on every machine.
  mkModuleArgs = {
    extraArgs ? {},
  }: {
    _module.args = {inherit inputs;} // extraArgs;
  };

  # Imported by every machine. Each module is inert until its option is set.
  commonBase = [
    inputs.impermanence.nixosModules.impermanence
    inputs.home-manager.nixosModules.home-manager
    ../modules/base.nix
    ../modules/nix-maintenance.nix # nh clean (replaces nix.gc)
    ../modules/shell/system.nix # starship with user@host for root/admin
    # rootfs.nix declares `clanarchy.rootfs`; each backend guards its body on it.
    ../modules/rootfs.nix
    ../modules/zfs-impermanence.nix
    ../modules/btrfs-impermanence.nix
    ../modules/vm-variant.nix
    ../modules/locale.nix
    ../modules/networking/mdns.nix
    ../modules/networking/resolved.nix
    ../modules/networking/initrd-ssh.nix
    # Pins every clan machine's host key on every address it answers on.
    ../modules/networking/clan-known-hosts.nix
    ../modules/hardware/cpu.nix
    ../modules/hardware/gpu.nix
    ../modules/hardware/zsa.nix
    ../modules/hardware/yubikey-u2f.nix
    # Fleet-wide because the shared umbriel-hm.nix reads its option.
    ../modules/hardware/convertible.nix
    ../modules/virtualisation.nix
    # Declarative containers for both tiers, plus their assertions.
    ../modules/containers/nspawn.nix
    ../modules/containers/podman-netns.nix
    ../modules/containers/assertions.nix
    # Distributed builds; client and server roles off by default.
    ../modules/nix-remote-builder.nix
    # The binary cache (Harmonia on ernst) and its substituter.
    ../modules/nix-cache.nix
    ../modules/users/admin.nix
    ../modules/users/rbac.nix # only the admin role holds wheel (lib/people.nix)
    ../modules/observability/zfs-ntfy.nix
  ];

  # Workstations: adds stylix, display and apps. ernst does not take this list.
  commonHeadful =
    commonBase
    ++ [
      inputs.stylix.nixosModules.stylix
      ../modules/hardware/display.nix
      # One-passphrase boot; asserts btrfs.
      ../modules/desktop/single-password-boot.nix
      ../modules/networking/skynet-dns-nm.nix
      ../modules/apps
      # Desktop, greeter, Steam and the people; each guarded by its own option.
      ../modules/desktop/greeter.nix
      ../modules/desktop/gamescope.nix
      ../modules/desktop/umbriel.nix
      ../modules/users/lgo.nix
      ../modules/users/sabine.nix
      ../modules/users/sgo.nix
      # Watched darktable export folder pushed to Immich (miralda, jens).
      ../modules/immich-upload.nix
    ];
}
