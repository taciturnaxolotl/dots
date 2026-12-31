# Generate a JSON-serialisable manifest of all machines and their services.
#
# Called from flake.nix:
#   services-manifest = import ./lib/services-manifest.nix {
#     configSets = [ ... ];
#     inherit lib;
#   };
#
# Evaluate with:
#   nix eval --json .#services-manifest

{
  configSets,
  lib,
}:

(import ./services.nix { inherit lib; }).mkMachinesManifest configSets
