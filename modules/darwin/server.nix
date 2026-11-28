{ config, lib, ... }:
let
  stoker = import ../../lib/stoker.nix;
in
{
  # Darwin half of modules/nixos/nix-cache.nix and modules/nixos/services/stoker.nix.
  # Server-only: off the tailnet every nix command pays ~30s of substituter retries.
  config = lib.mkMerge [
    {
      services.stoker-agent = {
        enable = true;
        settings.auth = {
          mode = "tailscale";
          allowed_nodes = [ stoker.coordinator ];
          read_allowed_users = stoker.adminUsers;
        };
      };

      # Remove once stoker flake input includes the upstream socketfilterfw hook.
      system.activationScripts.postActivation.text = lib.mkAfter ''
        /usr/libexec/ApplicationFirewall/socketfilterfw --add ${lib.escapeShellArg (lib.getExe config.services.stoker-agent.package)} >/dev/null 2>&1 || true
        /usr/libexec/ApplicationFirewall/socketfilterfw --unblockapp ${lib.escapeShellArg (lib.getExe config.services.stoker-agent.package)} >/dev/null 2>&1 || true
      '';
    }

    (lib.mkIf config.nix.enable {
      nix.settings = {
        extra-substituters = [ "http://prattle:8091/dots" ];
        extra-trusted-public-keys = [ "dots:Mgol9jjaoUcN6pfgLetO3fe/JAm/fVpKXYBZaQ1MhFM=" ];
        # deploy-rs copies the unsigned CI-built closure in as kierank.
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
