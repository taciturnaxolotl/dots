{
  config,
  lib,
  pkgs,
  ...
}:
let
  stoker = import ../../lib/stoker.nix;
in
{
  # Darwin half of modules/nixos/nix-cache.nix and modules/nixos/services/stoker.nix.
  # Server-only: off the tailnet every nix command pays ~30s of substituter retries.
  config = lib.mkMerge [
    {
      # Headless: skip every options.json-based manual; they trip Determinate Nix's context warning.
      documentation.enable = false;
      system.tools.darwin-uninstaller.enable = false;
      home-manager.sharedModules = [ { manual.manpages.enable = false; } ];

      age.secrets.attic-push.file = ../../secrets/attic-push.age;

      services.stoker-agent = {
        enable = true;
        environmentFile = config.age.secrets.attic-push.path;
        settings = {
          activation_timeout = "600s";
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
    }

    (lib.mkIf config.nix.enable {
      nix.settings = {
        extra-substituters = [ "http://prattle:8091/dots" ];
        extra-trusted-public-keys = [ "dots:Mgol9jjaoUcN6pfgLetO3fe/JAm/fVpKXYBZaQ1MhFM=" ];
        # Lets kierank copy unsigned closures in by hand (nix copy, manual builds).
        trusted-users = [ "kierank" ];
      };
    })

    # Determinate owns /etc/nix/nix.conf and rewrites it on upgrade; nix.custom.conf
    # is the `!include` seam it leaves for us. Its crash on an unreachable
    # substituter is fixed, unlike the stock 2.34 the NixOS module warns about.
    (lib.mkIf (!config.nix.enable) {
      environment.etc."nix/nix.custom.conf" = {
        # Hash of the installer's stub, so activation replaces it instead of aborting.
        knownSha256Hashes = [
          "3bd68ef979a42070a44f8d82c205cfd8e8cca425d91253ec2c10a88179bb34aa"
        ];
        text = ''
          extra-substituters = http://prattle:8091/dots
          extra-trusted-public-keys = dots:Mgol9jjaoUcN6pfgLetO3fe/JAm/fVpKXYBZaQ1MhFM=
          extra-trusted-users = kierank
        '';
      };
    })
  ];
}
