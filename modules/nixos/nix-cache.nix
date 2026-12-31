{ ... }:
let
  stoker = import ../../lib/stoker.nix;
in
{
  nix.settings = {
    extra-substituters = [ "${stoker.cacheUrl}/dots" ];
    extra-trusted-public-keys = [ "dots:Mgol9jjaoUcN6pfgLetO3fe/JAm/fVpKXYBZaQ1MhFM=" ];
    # if the cache is down we don't want to die :)
    fallback = true;
  };
}
