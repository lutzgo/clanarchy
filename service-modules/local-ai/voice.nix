# roles.voice: Wyoming STT (faster-whisper) and TTS (piper) for Home Assistant Assist, on CPU.
# Separate from roles.speech (whisper.cpp, OpenAI protocol): different protocol, different weights.
# Models are pulled at runtime (directory layouts); they carry no state.
{
  lib,
  mkBridges,
}: {
  description = "Wyoming speech-to-text and text-to-speech for Home Assistant Assist.";

  interface.options = {
    stt = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run wyoming-faster-whisper.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 10300;
        description = "Loopback port. 10300 is Wyoming's conventional STT port.";
      };
      model = lib.mkOption {
        type = lib.types.str;
        default = "turbo";
        description = ''
          faster-whisper model name.  "turbo" is large-v3-turbo — the same
          weights roles.speech runs, in the other format — and is the largest
          one that stays comfortably realtime on this CPU.
        '';
      };
      language = lib.mkOption {
        type = lib.types.str;
        default = "de";
        description = ''
          PINNED, unlike roles.speech's "auto", and the difference is the
          workload rather than an inconsistency.  roles.speech transcribes
          dictated prose where a mispinned language mangles English package
          names.  Assist transcribes short commands, where "auto" spends its
          detection budget on two seconds of audio and mis-detects often
          enough to matter.  Home Assistant's pipeline also carries its own
          language, and the two disagreeing is a confusing failure.
        '';
      };
      beamSize = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 1;
        description = ''
          1, not the module's default of 5.  A voice command is short and
          latency is the whole experience; beam search buys accuracy on long
          prose, which is not what this endpoint transcribes.
        '';
      };
    };

    tts = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run wyoming-piper.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 10200;
        description = "Loopback port. 10200 is Wyoming's conventional TTS port.";
      };
      voice = lib.mkOption {
        type = lib.types.str;
        default = "de_DE-thorsten-medium";
        description = ''
          Piper voice.  `-medium` rather than `-high`: on a CPU the high
          variant is several times slower to synthesise and the difference is
          inaudible through a phone speaker, which is what will play it.
        '';
      };
    };

    exposeOn = lib.mkOption {
      default = [];
      description = ''
        Containers that may reach the voice servers.  Same shape and same
        three-part hazard as everywhere else in this module; see the header.

        Each entry opens BOTH ports on its address — a pipeline needs STT and
        TTS together, and splitting them would be two lists that can
        disagree.
      '';
      type = lib.types.listOf (lib.types.submodule {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            example = "hass";
          };
          address = lib.mkOption {
            type = lib.types.str;
            example = "fdca:fe93::1";
          };
          allowedSource = lib.mkOption {
            type = lib.types.str;
            example = "fdca:fe93::2";
          };
        };
      });
    };
  };

  perInstance = {settings, ...}: {
    nixosModule = {
      pkgs,
      lib,
      ...
    }:
      lib.mkMerge [
        {
          services.wyoming.faster-whisper.servers.assist = lib.mkIf settings.stt.enable {
            enable = true;
            uri = "tcp://127.0.0.1:${toString settings.stt.port}";
            inherit (settings.stt) model language beamSize;
            device = "cpu";

            # Off: mDNS would advertise on every host interface; HA is configured by address.
            zeroconf.enable = false;
          };

          services.wyoming.piper.servers.assist = lib.mkIf settings.tts.enable {
            enable = true;
            uri = "tcp://127.0.0.1:${toString settings.tts.port}";
            inherit (settings.tts) voice;
            zeroconf.enable = false;
          };

          # Static users: DynamicUser + impermanence fails with 238/STATE_DIRECTORY.
          users.users.wyoming-faster-whisper = lib.mkIf settings.stt.enable {
            isSystemUser = true;
            group = "wyoming";
            description = "Wyoming speech-to-text";
          };
          users.users.wyoming-piper = lib.mkIf settings.tts.enable {
            isSystemUser = true;
            group = "wyoming";
            description = "Wyoming text-to-speech";
          };
          users.groups.wyoming = {};

          systemd.services.wyoming-faster-whisper-assist = lib.mkIf settings.stt.enable {
            serviceConfig = {
              DynamicUser = lib.mkForce false;
              Group = "wyoming";
            };
          };
          systemd.services.wyoming-piper-assist = lib.mkIf settings.tts.enable {
            serviceConfig = {
              DynamicUser = lib.mkForce false;
              Group = "wyoming";
            };
          };

          # Persisted only to avoid a 1.6 GiB download per boot.
          environment.persistence."/persist".directories = [
            {
              directory = "/var/lib/wyoming";
              user = "root";
              group = "root";
              mode = "0755";
            }
          ];
        }

        (mkBridges {
          inherit pkgs;
          unit = "wyoming-stt-bridge";
          what = "wyoming-faster-whisper";
          targetPort = settings.stt.port;
          bridges = lib.optionals settings.stt.enable settings.exposeOn;
          extraAfter = ["wyoming-faster-whisper-assist.service"];
        })

        (mkBridges {
          inherit pkgs;
          unit = "wyoming-tts-bridge";
          what = "wyoming-piper";
          targetPort = settings.tts.port;
          bridges = lib.optionals settings.tts.enable settings.exposeOn;
          extraAfter = ["wyoming-piper-assist.service"];
        })
      ];
  };
}
