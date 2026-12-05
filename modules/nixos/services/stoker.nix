{
  config,
  lib,
  pkgs,
  ...
}:
let
  stoker = import ../../../lib/stoker.nix;
  isServer = config.atelier.machine.enable && config.atelier.machine.type == "server";
  isCoordinator = config.atelier.stoker.coordinator;
in
{
  options.atelier.stoker.coordinator = lib.mkEnableOption "stoker deployment coordinator on this host";

  config = lib.mkMerge [
    (lib.mkIf isServer {
      # Every push to main lands a new generation; nh.clean prunes the store, this caps /boot.
      boot.loader.systemd-boot.configurationLimit = lib.mkDefault 20;

      age.secrets.attic-push.file = ../../../secrets/attic-push.age;

      services.stoker-agent = {
        enable = true;
        environmentFile = config.age.secrets.attic-push.path;
        settings = {
          two_stage = true;
          cache_push_cmd = [ (lib.getExe (stoker.cachePush pkgs)) ];
          auth = {
            mode = "tailscale";
            allowed_nodes = [ stoker.coordinator ];
            # CI deploys straight to agents when the coordinator is down.
            allowed_tags = stoker.deployTags;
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
          # Deploys stay on main; diffs may evaluate any pushed branch, or an
          # uncommitted tree from `stoker diff --uncommitted` (write access only).
          diff_branches = [ "*" ];
          allow_uncommitted_diff = true;
          push_cache_on_local_build = true;
          auth = {
            mode = "tailscale";
            allowed_tags = stoker.deployTags;
            allowed_users = stoker.adminUsers;
            allow_all_tailnet_read = true;
          };
          # Also the CLI's --nodes-file when CI deploys without the coordinator.
          nodes = builtins.fromJSON (builtins.readFile ../../../lib/deploy-targets.json);
        };
      };
    })
  ];
}
