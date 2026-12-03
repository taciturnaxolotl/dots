# bgremove: emojibot's background removal (CarveKit tracer_b7) on the nvidia GPU.
{ config, lib, ... }:

let
  cfg = config.atelier.services.bgremove;
in
{
  options.atelier.services.bgremove = {
    enable = lib.mkEnableOption "self-hosted background removal";

    port = lib.mkOption {
      type = lib.types.port;
      default = 7480;
    };

    _ports = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = lib.optional cfg.enable cfg.port;
      internal = true;
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.docker.enable = true;
    virtualisation.oci-containers.backend = "docker";

    systemd.tmpfiles.rules = [ "d /var/lib/bgremove 0755 root root -" ];

    virtualisation.oci-containers.containers.bgremove = {
      # latest-cuda, the final upstream build; pinned so a retag can't change torch/CUDA.
      image = "anodev/carvekit@sha256:c2acdb2952b507095d7eb55e8bea47afb1e4d1515172544fce1fc0c7c2a7577e";
      volumes = [
        "${./bgremove.py}:/srv/bgremove.py:ro"
        "/var/lib/bgremove:/root/.cache/carvekit"
      ];
      workdir = "/srv";
      cmd = [
        "uvicorn"
        "bgremove:app"
        "--host"
        "0.0.0.0"
        "--port"
        (toString cfg.port)
      ];
      extraOptions = [
        # Host network so the NixOS firewall applies; a published port would reach the LAN.
        "--network=host"
        # By CDI name, not --gpus=all; see arm.nix.
        "--device=nvidia.com/gpu=all"
      ];
    };
  };
}
