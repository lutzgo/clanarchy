# mkBridges: publish a loopback port to one container over a point-to-point veth.
# A bridge is socket + proxy + firewall accept; the veth is the consumer's extraVeths.<name>.
{lib}: {
  pkgs,
  unit,
  what,
  targetPort,
  bridges,
  extraAfter ? [],
}: {
  systemd.sockets = lib.listToAttrs (map (b: {
      name = "${unit}-${b.name}";
      value = {
        description = "${what} listener for ${b.name}";
        wantedBy = ["sockets.target"];
        socketConfig = {
          # A literal address, never a wildcard: the only peer of that /128 is one container.
          ListenStream = "[${b.address}]:${toString targetPort}";
          BindIPv6Only = "ipv6-only";

          # The veth exists only while the peer container runs; the socket must outlive it.
          FreeBind = true;
        };
      };
    })
    bridges);

  systemd.services = lib.listToAttrs (map (b: {
      name = "${unit}-${b.name}";
      value = {
        description = "Proxy ${what} to ${b.name}";
        after = ["${unit}-${b.name}.socket"] ++ extraAfter;
        # Socket-activated: with wantedBy, socket-proxyd exits 1 ("Didn't get any sockets passed in").
        requires = ["${unit}-${b.name}.socket"];

        serviceConfig = {
          ExecStart = lib.concatStringsSep " " [
            "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd"
            "127.0.0.1:${toString targetPort}"
          ];
          Restart = "on-failure";
          RestartSec = "10s";
          DynamicUser = true;
          NoNewPrivileges = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          MemoryDenyWriteExecute = true;

          # AF_INET is required: the listener is v6, but the proxy dials 127.0.0.1.
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];

          CapabilityBoundingSet = [""];
          AmbientCapabilities = [""];
          SystemCallFilter = ["@system-service" "~@resources" "~@privileged"];
          SystemCallErrorNumber = "EPERM";
          SystemCallArchitectures = "native";
          ProtectProc = "invisible";
          ProcSubset = "pid";
          ProtectClock = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          RemoveIPC = true;
          UMask = "0077";
          IPAddressDeny = "any";
          IPAddressAllow = ["localhost" "${b.address}/128" "${b.allowedSource}/128"];
        };
      };
    })
    bridges);

  # Appended to nixos-fw: after allowedTCPPorts, before the catch-all refuse.
  # Debug a timeout: ip6tables -L nixos-fw -n | grep <port>; ip -6 addr show dev <veth>.
  networking.firewall.extraCommands =
    lib.concatMapStrings (b: ''
      ip6tables -A nixos-fw -s ${b.allowedSource}/128 \
        -p tcp -m tcp --dport ${toString targetPort} -j nixos-fw-accept
    '')
    bridges;
}
