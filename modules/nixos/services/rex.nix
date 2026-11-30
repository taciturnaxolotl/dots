{
  config,
  lib,
  ...
}:
let
  stoker = import ../../../lib/stoker.nix;
  isServer = config.atelier.machine.enable && config.atelier.machine.type == "server";
in
{
  # The login server runs one Rex server per account, as that account, so
  # sessions get kierank's shell and environment. Tailscale Serve tells it who
  # is calling; the tailnet is shared, so only Kieran's login maps to an account.
  # Reach it from the Mac app at https://<host>.forest-regulus.ts.net (port 7297).
  config = lib.mkIf isServer {
    services.rex.loginServer = {
      enable = true;
      accounts.kierank.principals = map (login: "tailscale:${login}") stoker.adminUsers;
      tailscaleServe.enable = true;
    };
  };
}
