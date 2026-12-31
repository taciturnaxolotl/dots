{ ... }:
let
  stoker = import ../../lib/stoker.nix;
in
{
  # Custom-built packages come from prattle's tailnet-only attic cache instead of being compiled on every deploy.
  # It is public, so pulling needs no token; the tailscale0 firewall is the gate.
  #
  # Darwin half: modules/darwin/server.nix.
  nix.settings = {
    extra-substituters = [ "${stoker.cacheUrl}/dots" ];
    extra-trusted-public-keys = [ "dots:Mgol9jjaoUcN6pfgLetO3fe/JAm/fVpKXYBZaQ1MhFM=" ];
    # Without this, a build fails whenever prattle can't be reached.
    fallback = true;
  };
}
