# VM test: the nspawn tier (modules/containers/) on a host shaped like ernst —
# a VLAN-filtering br0 with DefaultPVID none, containers on VLAN 90 — with the
# generated dirs and secrets units doing their real work.
#
# What evaluation cannot see and this does:
#   - staged secrets reach a unit INSIDE the container (AGENTS.md §5: clan
#     var paths do not exist in there; the failure is a silent
#     243/CREDENTIALS), with the modes the staging unit promises;
#   - a missing tolerant var stages empty and the container still runs;
#   - a missing `required` var fails staging with a message that names the
#     fix and keeps the container down — and the container recovers once the
#     var exists;
#   - the container's port carries VLAN 90 and the container gets an address
#     over it (an untagged port on this bridge is silently unreachable);
#   - nothing fails inside a container while the host looks clean
#     (`systemctl --failed` on the host never shows a container's units).
#
# The DHCP server on br0 stands in for the UDM; ernst's containers get theirs
# from the router.
{
  pkgs,
  lib ? pkgs.lib,
}:
pkgs.testers.runNixOSTest {
  name = "clanarchy-containers";

  nodes.host = {...}: {
    imports = [
      ../../modules/containers/nspawn.nix
      ../../modules/containers/podman-netns.nix
      ../../modules/containers/assertions.nix
    ];

    virtualisation.memorySize = 2048;
    # The test framework's own eth1 is not needed: everything here is on br0.
    virtualisation.vlans = [];

    networking.useNetworkd = true;
    networking.useDHCP = false;

    # ernst's br0, in small: VLAN filtering, fail-closed default PVID, and
    # the host's own leg on VLAN 90 (on ernst the host is on 50 and the
    # router serves 90; here the host plays the router).
    systemd.network.netdevs."50-br0" = {
      netdevConfig = {
        Kind = "bridge";
        Name = "br0";
      };
      bridgeConfig = {
        VLANFiltering = true;
        DefaultPVID = "none";
      };
    };
    systemd.network.networks."50-br0" = {
      matchConfig.Name = "br0";
      address = ["10.0.90.1/24"];
      networkConfig = {
        DHCPServer = true;
        ConfigureWithoutCarrier = true;
      };
      dhcpServerConfig = {
        PoolOffset = 100;
        PoolSize = 50;
      };
      bridgeVLANs = [
        {
          VLAN = 90;
          PVID = 90;
          EgressUntagged = 90;
        }
      ];
      linkConfig.RequiredForOnline = "no";
    };
    networking.firewall.interfaces.br0.allowedUDPPorts = [67];

    # The guarded state mount: a tmpfs whose SOURCE is a name the dirs units
    # can be told to expect, as ernst's expect `zdata/state`.
    virtualisation.fileSystems."/srv/state" = {
      device = "vmstate";
      fsType = "tmpfs";
    };

    # The "clan vars": one present at boot, one only later.
    environment.etc."test-vars/app-secret" = {
      text = "s3cret";
      mode = "0400";
    };

    clanarchy.containerDefaults = {
      bridge = "br0";
      vlan = 90;
      resolver = "10.0.90.1";
      searchDomain = "test.lan";
      stateMount = "/srv/state";
      stateSource = "vmstate";
    };

    clanarchy.containers.app = {
      enable = true;
      mac = "02:00:00:90:00:71";
      stateDirs = [
        {
          path = "/srv/state/app";
          owner = 3071;
          group = 3071;
          mode = "0700";
        }
      ];
      secrets."app.env" = {
        APP_ID.value = "app-id";
        APP_SECRET.file = "/etc/test-vars/app-secret";
        APP_KEYS = {
          file = "/etc/test-vars/app-secret";
          prefix = "first;";
        };
        # Tolerant and missing: must stage EMPTY, not stop the container.
        APP_OPTIONAL.file = "/etc/test-vars/never-generated";
      };
      config = {...}: {
        systemd.services.probe = {
          wantedBy = ["multi-user.target"];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            EnvironmentFile = "/run/app-secrets/app.env";
          };
          script = ''
            echo "id=$APP_ID secret=$APP_SECRET optional=[$APP_OPTIONAL]" > /run/probe-out
          '';
        };
      };
    };

    clanarchy.containers.strict = {
      enable = true;
      mac = "02:00:00:90:00:72";
      secrets."strict.env".SESSION_KEY = {
        file = "/run/test-vars/strict-key";
        required = true;
      };
      config = {...}: {};
    };
  };

  testScript = ''
    def inside(name, cmd):
        return host.succeed(f"nixos-container run {name} -- {cmd}")

    host.wait_for_unit("multi-user.target")

    with subtest("dirs: the guard accepts the right mount and creates the dir"):
        host.succeed("systemctl is-active app-dirs")
        out = host.succeed("stat -c '%u:%g %a' /srv/state/app").strip()
        assert out == "3071:3071 700", out

    with subtest("secrets: staged with the promised modes and content"):
        host.succeed("systemctl is-active app-secrets")
        assert host.succeed("stat -c %a /run/app-secrets").strip() == "711"
        assert host.succeed("stat -c '%U %a' /run/app-secrets/app.env").strip() == "root 400"
        env = host.succeed("cat /run/app-secrets/app.env")
        # Line order is attribute order (alphabetical); EnvironmentFile= does not care.
        assert sorted(env.splitlines()) == ["APP_ID=app-id", "APP_KEYS=first;s3cret", "APP_OPTIONAL=", "APP_SECRET=s3cret"], repr(env)

    with subtest("the app container runs, and its unit read the staged file"):
        host.wait_for_unit("container@app.service")
        host.wait_until_succeeds("nixos-container run app -- systemctl is-active probe", timeout=120)
        out = inside("app", "cat /run/probe-out").strip()
        assert out == "id=app-id secret=s3cret optional=[]", out

    with subtest("nothing failed inside the container"):
        host.wait_until_succeeds("nixos-container run app -- systemctl is-system-running --wait | grep -qx running", timeout=180)
        failed = inside("app", "systemctl --failed --no-legend --plain").strip()
        assert failed == "", f"failed inside app: {failed}"

    with subtest("vb-app carries VLAN 90 untagged, and DHCP works over it"):
        port_vlans = host.succeed("bridge -j vlan show dev vb-app")
        assert '"vlan":90' in port_vlans.replace(" ", ""), port_vlans
        host.wait_until_succeeds("nixos-container run app -- ip -4 -o addr show dev eth0 | grep -q 'inet 10.0.90.'", timeout=120)

    with subtest("a missing required var keeps the container down, with the fix named"):
        host.fail("systemctl is-active strict-secrets")
        journal = host.succeed("journalctl -u strict-secrets --no-pager")
        assert "SESSION_KEY is missing or empty" in journal, journal
        assert "clan vars generate" in journal, journal
        host.fail("systemctl is-active container@strict")

    with subtest("...and recovers once the var exists"):
        host.succeed("install -D -m 0400 /dev/stdin /run/test-vars/strict-key <<< k3y")
        host.succeed("systemctl restart strict-secrets")
        host.succeed("systemctl start container@strict")
        host.wait_for_unit("container@strict.service")
        assert host.succeed("cat /run/strict-secrets/strict.env") == "SESSION_KEY=k3y\n"

    with subtest("the host itself is clean once strict recovered"):
        host.succeed("systemctl reset-failed")
        host.wait_until_succeeds("nixos-container run strict -- systemctl is-system-running --wait | grep -qx running", timeout=180)
        failed = host.succeed("systemctl --failed --no-legend --plain").strip()
        assert failed == "", f"failed on host: {failed}"
  '';
}
