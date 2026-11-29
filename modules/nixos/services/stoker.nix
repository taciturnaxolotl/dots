{ config, lib, ... }:
let
  stoker = import ../../../lib/stoker.nix;
  targets = builtins.fromJSON (builtins.readFile ../../../lib/deploy-targets.json);
  isServer = config.atelier.machine.enable && config.atelier.machine.type == "server";
  isCoordinator = config.atelier.stoker.coordinator;
in
{
  options.atelier.stoker.coordinator = lib.mkEnableOption "stoker deployment coordinator on this host";

  config = lib.mkMerge [
    (lib.mkIf isServer {
      # Every push to main lands a new generation, so cap what accumulates.
      boot.loader.systemd-boot.configurationLimit = lib.mkDefault 20;
      nix.gc = {
        automatic = lib.mkDefault true;
        dates = lib.mkDefault "weekly";
        options = lib.mkDefault "--delete-older-than 14d";
      };

      services.stoker-agent = {
        enable = true;
        settings = {
          two_stage = true;
          auth = {
            mode = "tailscale";
            allowed_nodes = [ stoker.coordinator ];
            read_allowed_users = stoker.adminUsers;
          };
        };
      };
    })

    (lib.mkIf isCoordinator {
      # Emulate aarch64-linux so the coordinator can eval configs with IFDs (e.g. knot-rs).
      boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

      services.stoker-coordinator = {
        enable = true;
        settings = {
          repo_url = stoker.repoUrl;
          default_branch = "main";
          auth = {
            mode = "tailscale";
            allowed_tags = stoker.deployTags;
            allowed_users = stoker.adminUsers;
            allow_all_tailnet_read = true;
          };
          nodes = lib.mapAttrs (name: system: {
            address = "${name}.${stoker.tailnetDomain}:${toString stoker.agentPort}";
            inherit system;
          }) targets;
        };
      };
    })
  ];
}
