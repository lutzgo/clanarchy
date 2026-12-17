# MatrixRTC for Element Call: voice and video calls in Element X, through our own SFU.
#
#   rtc.goclan.org (Traefik, both entrypoints)
#     /sfu/get, /get_token, /healthz -> lk-jwt-service :8080. Swaps a Matrix OpenID token for a
#        LiveKit token. It verifies the token against the user's homeserver, and only users of
#        matrix.goclan.org may create rooms (LIVEKIT_FULL_ACCESS_HOMESERVERS); guests from other
#        servers can only join a call one of ours started.
#     everything else -> LiveKit :7880, the signalling websocket. Every request needs a JWT that
#        only lk-jwt-service can mint (shared key below).
#   WAN 7882/udp + 7881/tcp -> 10.0.90.39 (UDM-Pro DNATs, ledger L30): the media itself. Not
#     HTTP, so not Traefik — the mail container's situation (L19/L20). ONE muxed UDP port instead
#     of LiveKit's default 50000–51000 range, so the forward is two rules, not a thousand ports;
#     7881/tcp is ICE-TCP for networks that block UDP.
#
# LiveKit learns the public address by STUN (`use_external_ip`), because the WAN address is not
# ours to pin. It advertises 10.0.90.39 too, for clients at home: the UDM has no NAT loopback.
#
# No state: rooms live in memory, and both services run as DynamicUser with nothing on disk.
{
  config,
  pkgs,
  ...
}: let
  traefikAddr = "10.0.90.12";
  baseDomain = "goclan.org";
  signalPort = 7880;
  tcpPort = 7881;
  udpPort = 7882;
  jwtPort = 8080;
  secretsDir = "/run/rtc-secrets";
  keyGen = config.clan.core.vars.generators.livekit-key;
  # Built from the staged env file by livekit-keys below; LiveKit and lk-jwt-service both read it.
  keyFile = "/run/livekit-keys/keys.yaml";
in {
  # The one API key pair between lk-jwt-service and LiveKit. Rotating it ends calls in progress.
  clan.core.vars.generators.livekit-key = {
    files."secret" = {
      secret = true;
      restartUnits = ["rtc-secrets.service" "container@rtc.service"];
    };
    runtimeInputs = [pkgs.openssl pkgs.coreutils];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/secret"
    '';
  };

  clanarchy.containers.rtc = {
    enable = true;
    mac = "02:00:00:90:00:1f";

    secrets."livekit.env".LIVEKIT_SECRET = {
      file = keyGen.files."secret".path;
      required = true;
    };

    allowFrom = [
      {
        peer = traefikAddr;
        port = signalPort;
      }
      {
        peer = traefikAddr;
        port = jwtPort;
      }
      # Media from anywhere: the far end of a call is a phone on whatever network it is on.
      # peer = null omits `-s`, as mail's ports do.
      {
        peer = null;
        port = udpPort;
        proto = "udp";
      }
      {
        peer = null;
        port = tcpPort;
      }
    ];

    config = {lib, ...}: {
      time.timeZone = "Europe/Berlin";

      # `<keyname>: <secret>`, the format both services want; root-only, read via LoadCredential.
      systemd.services.livekit-keys = {
        description = "Write the LiveKit key file from the staged secret";
        before = ["livekit.service" "lk-jwt-service.service"];
        requiredBy = ["livekit.service" "lk-jwt-service.service"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          EnvironmentFile = "${secretsDir}/livekit.env";
        };
        script = ''
          install -d -m 0700 /run/livekit-keys
          umask 077
          printf 'lk-jwt-service: %s\n' "$LIVEKIT_SECRET" > ${keyFile}
        '';
      };

      services.livekit = {
        enable = true;
        inherit keyFile;
        settings = {
          port = signalPort;
          rtc = {
            udp_port = udpPort;
            tcp_port = tcpPort;
            # LiveKit opens the single muxed port only when no ICE port range is set: a range
            # takes precedence (mediatransportutil rtcconfig). The module defaults it to
            # 50000–51000, which left 7882 closed and media on unforwarded random ports.
            port_range_start = 0;
            port_range_end = 0;
            use_external_ip = true;
            # The UDM does no NAT loopback, so a phone at home cannot reach the public address
            # it is given. Offer 10.0.90.39 as well; clients pick whichever connects.
            advertise_internal_ip = true;
            # Validation sends a packet to the public address and waits for it to come back,
            # which needs that same loopback: it can only time out here, costing 5 s per start.
            skip_external_ip_validation = true;
          };
          # Matrix rooms are created by lk-jwt-service on demand, not by clients.
          room.auto_create = false;
        };
      };

      services.lk-jwt-service = {
        enable = true;
        livekitUrl = "wss://rtc.${baseDomain}";
        inherit keyFile;
        port = jwtPort;
      };
      # Only our users may start a call (create a LiveKit room).
      systemd.services.lk-jwt-service.environment.LIVEKIT_FULL_ACCESS_HOMESERVERS = "matrix.${baseDomain}";

      documentation.enable = false;
      documentation.nixos.enable = false;
    };
  };
}
