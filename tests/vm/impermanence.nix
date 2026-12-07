# VM test: the stage-1 rollback really rolls back, on a disk laid out by the
# fleet's own disko template. `check` cannot see any of this — it is the
# initrd, the partlabels and the snapshots — and every way it has broken here
# so far (ernst a month without @blank, jens' LUKS partlabel, birte's 0755
# /var/tmp) evaluated cleanly.
#
# disko's makeDiskoTest partitions an empty disk with the template, installs
# a system onto it, and boots it under EFI. The installed system carries
# exactly the fleet's impermanence modules (rootfs.nix and both backends,
# guarded as in commonBase); nothing else of the fleet, so a failure here is
# about rollback and not about a desktop.
#
#   backend = "btrfs"  first boot seeds @root-blank/@home-blank itself
#   backend = "zfs"    first boot has no @blank: the tripwire must be RED;
#                      then the operator step (zfs snapshot …@blank) and the
#                      same reboot checks
{
  pkgs,
  inputs,
  backend,
}: let
  inherit (pkgs) lib;
  nixpkgs = inputs.nixpkgs;
  # disko's test library reads `boot.initrd.systemd.enable`, which this
  # nixpkgs removed (systemd stage 1 is the only initrd), and reading a
  # removed option throws. Patched rather than shimmed: a removed option
  # cannot be redeclared. --replace-warn: once disko drops the read, this
  # warns instead of failing, and can go.
  disko = pkgs.applyPatches {
    name = "disko-systemd-initrd";
    src = inputs.clan-core.inputs.disko;
    postPatch = ''
      substituteInPlace lib/tests.nix \
        --replace-warn '(!config.boot.initrd.systemd.enable)' 'false' \
        --replace-warn 'lib.mkIf config.boot.initrd.systemd.enable' 'lib.mkIf true'
    '';
  };
  diskoLib = import "${disko}/lib" {
    inherit lib;
    makeTest = import "${nixpkgs}/nixos/tests/make-test-python.nix";
    eval-config = import "${nixpkgs}/nixos/lib/eval-config.nix";
    qemu-common = import "${nixpkgs}/nixos/lib/qemu-common.nix";
  };

  # Unencrypted: a passphrase prompt in stage 1 would need console typing,
  # and the encrypted layouts change only how the device appears, not what
  # the rollback does once it has one.
  diskoConfig =
    if backend == "btrfs"
    then
      import ../../modules/disko/btrfs.nix {
        device = "/dev/vda"; # replaced by makeDiskoTest
        diskName = "vmtest";
      }
    else
      import ../../modules/disko/base.nix {
        device = "/dev/vda";
        diskName = "vmtest";
        enableEncryption = false;
      };

  # The pool is imported by the installer VM and then by the booted one;
  # with the same hostId it imports without -f (forceImportRoot is off).
  hostId = "8425e349";

  # Every boot, not only the last: a rollback that leaves a stub where a
  # directory should be breaks PrivateTmp, and nscd, logind and dbus then
  # fail to spawn while every file check above still passes. That is how
  # the /tmp stub was found.
  noFailedUnits = ''
    def assert_no_failed_units(allowed=()):
        failed = machine.succeed("systemctl --failed --no-legend --plain | awk '{print $1}'").split()
        unexpected = [u for u in failed if u not in allowed]
        assert not unexpected, f"failed units: {unexpected}"
  '';

  # Both backends: the state the reboot discarded is kept, readable, and
  # pruned to keepPrevious.
  keptScript = ''
    with subtest("the rolled-back root and home are kept, with the junk in them"):
        print(machine.succeed("clanarchy-rolled-back"))
        old = "/run/clanarchy-rolled-back/old-roots"
        machine.succeed(f"grep -qx gone {old}/@root-*/etc/vmtest-junk")
        machine.succeed(f"grep -qx gone {old}/@root-*/root/vmtest-junk")
        machine.succeed(f"grep -qx gone {old}/@home-*/vmtest-junk")
        # The blank sits beside them, for the diff in docs/guides/impermanence.md.
        machine.succeed("test -d /run/clanarchy-rolled-back/@root-blank/etc")
        machine.fail("test -e /run/clanarchy-rolled-back/@root-blank/etc/vmtest-junk")
        machine.succeed("clanarchy-rolled-back umount")
        machine.fail("mountpoint -q /run/clanarchy-rolled-back")

    with subtest("only keepPrevious = 2 survive, oldest pruned"):
        for _ in range(2):
            machine.shutdown()
            machine.start()
            machine.wait_for_unit("multi-user.target")
            assert_no_failed_units()
        machine.succeed("clanarchy-rolled-back")
        for sub in ("@root", "@home"):
            n = machine.succeed(f"ls -1d {old}/{sub}-* | wc -l").strip()
            assert n == "2", f"{sub}: {n} kept, expected 2"
        # The boot that held the junk is the oldest, and it is gone.
        machine.fail(f"cat {old}/@root-*/etc/vmtest-junk")
        machine.succeed("clanarchy-rolled-back umount")
  '';

  # Written before the reboot, judged after it.
  junkScript = ''
    machine.succeed("echo gone > /etc/vmtest-junk")
    machine.succeed("echo gone > /root/vmtest-junk")
    machine.succeed("echo gone > /home/vmtest-junk")
    machine.succeed("echo kept > /persist/vmtest-keep")
    machine_id = machine.succeed("cat /etc/machine-id").strip()
    machine.succeed("sync")

    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")

    with subtest("undeclared state is gone after the reboot"):
        machine.fail("test -e /etc/vmtest-junk")
        machine.fail("test -e /root/vmtest-junk")
        machine.fail("test -e /home/vmtest-junk")

    with subtest("declared state survives"):
        machine.succeed("grep -qx kept /persist/vmtest-keep")
        after = machine.succeed("cat /etc/machine-id").strip()
        assert after == machine_id, f"machine-id changed: {machine_id} -> {after}"

    with subtest("the tripwire is green"):
        machine.succeed("systemctl is-active clanarchy-impermanence-check")

    with subtest("no unit failed after the rollback"):
        assert_no_failed_units()

    with subtest("/var/tmp is 1777 (birte's PrivateTmp breakage)"):
        mode = machine.succeed("stat -c %a /var/tmp").strip()
        assert mode == "1777", f"/var/tmp is {mode}"
  '';
in
  diskoLib.testLib.makeDiskoTest {
    inherit pkgs;
    name = "clanarchy-impermanence-${backend}";
    disko-config = diskoConfig;
    extraInstallerConfig = lib.optionalAttrs (backend == "zfs") {networking.hostId = hostId;};
    extraSystemConfig = {
      imports = [
        inputs.impermanence.nixosModules.impermanence
        ../../modules/rootfs.nix
        ../../modules/btrfs-impermanence.nix
        ../../modules/zfs-impermanence.nix
      ];
      clanarchy.rootfs = backend;
      # 2, not the default 3: the test reboots past it to see the pruning.
      clanarchy.impermanence.keepPrevious = 2;
      networking.hostId = hostId;
    };
    extraTestScript =
      if backend == "btrfs"
      then ''
        ${noFailedUnits}
        machine.wait_for_unit("multi-user.target")
        with subtest("first boot: no unit failed"):
            assert_no_failed_units()
        with subtest("first boot seeded the blank snapshots"):
            machine.succeed("systemctl is-active clanarchy-impermanence-check")
            machine.succeed("btrfs subvolume list -a / | grep -q '@root-blank$'")
            machine.succeed("btrfs subvolume list -a / | grep -q '@home-blank$'")
        ${junkScript}
        ${keptScript}
      ''
      else ''
        ${noFailedUnits}
        machine.wait_for_unit("multi-user.target")
        with subtest("without @blank the tripwire is red"):
            machine.wait_until_fails("systemctl is-active clanarchy-impermanence-check")
            machine.succeed("systemctl is-failed clanarchy-impermanence-check")
        with subtest("first boot: nothing else failed"):
            assert_no_failed_units(allowed=("clanarchy-impermanence-check.service",))
        # The operator step from docs/guides/first-time-install.md.
        machine.succeed("zfs snapshot zroot/root@blank && zfs snapshot zroot/home@blank")
        machine.succeed("systemctl restart clanarchy-impermanence-check")
        ${junkScript}
        ${keptScript}
        with subtest("ZFS: the kept datasets are inert, @blank stayed on the live ones"):
            for line in machine.succeed("zfs get -H -o name,property,value readonly,mountpoint,canmount,mounted,exec,setuid,devices -r zroot/old-roots").splitlines():
                name, prop, value = line.split("\t")
                if name == "zroot/old-roots":
                    continue
                expected = {"readonly": "on", "mountpoint": "legacy", "canmount": "noauto", "mounted": "no", "exec": "off", "setuid": "off", "devices": "off"}[prop]
                assert value == expected, f"{name} {prop}={value}, expected {expected}"
            machine.succeed("zfs list -t snapshot zroot/root@blank zroot/home@blank")
            machine.succeed("findmnt -n -o SOURCE / | grep -qx zroot/root")
      '';
  }
