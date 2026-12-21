{
  config,
  lib,
  ...
}: let
  cfg = config.clanarchy.hardware;
in {
  options.clanarchy.hardware = {
    cpu = lib.mkOption {
      type = lib.types.enum ["amd" "intel" "arm"];
      default = "amd";
      description = "CPU/GPU vendor — selects hardware-specific drivers and env vars (ROCm vs Intel media). `arm` (gerald, a Raspberry Pi) selects neither: no microcode, the SoC's GPU comes from its own modules.";
    };
  };

  config = {
    hardware.cpu.amd.updateMicrocode = cfg.cpu == "amd";
    hardware.cpu.intel.updateMicrocode = cfg.cpu == "intel";
  };
}
