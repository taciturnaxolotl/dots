{ pkgs, ... }:
let
  stoker = import ../../lib/stoker.nix;
in
{
  environment.systemPackages = [ pkgs.stoker ];
  environment.variables.STOKER_COORDINATOR = "${stoker.coordinator}.${stoker.tailnetDomain}:${toString stoker.coordinatorPort}";
}
