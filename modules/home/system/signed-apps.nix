# macOS ties privacy grants to a binary's path and signature, and Nix changes both
# on every rebuild. Signed bundles in ~/Applications keep their grants.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.atelier.signedApps;
  inherit (config.home) homeDirectory;

  install = pkgs.writeShellScript "install-signed-app" ''
    set -eu
    bundle=$1 dest=$2 identity=$3 marker=Contents/Resources/source
    if cmp -s "$bundle/$marker" "$dest/$marker" && /usr/bin/codesign --verify --strict "$dest"; then
      exit 0
    fi

    # By hash, because renewed certificates share a name and codesign calls that ambiguous.
    hash=$(/usr/bin/security find-identity -v -p codesigning |
      /usr/bin/awk -v id="\"$identity\"" 'index($0, id) { print $2; exit }')
    [ -n "$hash" ] || { echo "no valid signing identity '$identity'" >&2; exit 1; }

    rm -rf "$dest.new"
    mkdir -p "$(dirname "$dest")"
    cp -R "$bundle" "$dest.new"
    chmod -R u+w "$dest.new"
    /usr/bin/codesign --force --timestamp=none --sign "$hash" "$dest.new"
    rm -rf "$dest"
    mv "$dest.new" "$dest"
  '';
in
{
  options.atelier.signedApps = {
    identity = lib.mkOption {
      type = lib.types.str;
      default = "Apple Development: Kieran Klukas (H5Q5XMWMJ2)";
      description = "Keychain code signing identity";
    };

    apps = lib.mkOption {
      default = { };
      description = "Command line programs to install as signed app bundles in ~/Applications";
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, config, ... }:
          {
            options = {
              package = lib.mkOption {
                type = lib.types.package;
                description = "Package whose main program goes in the bundle";
              };
              infoPlist = lib.mkOption {
                type = lib.types.attrsOf lib.types.anything;
                default = { };
                description = "Extra Info.plist keys";
              };
              bundle = lib.mkOption {
                type = lib.types.package;
                readOnly = true;
                description = "Unsigned bundle, for use as a launchd restart trigger";
              };
              path = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                description = "Where the signed bundle is installed";
              };
              executable = lib.mkOption {
                type = lib.types.str;
                readOnly = true;
                description = "The signed program inside the installed bundle";
              };
            };

            config = {
              infoPlist = {
                CFBundleIdentifier = "sh.dunkirk.${name}";
                CFBundleName = name;
                CFBundleExecutable = name;
                CFBundlePackageType = "APPL";
                LSUIElement = true;
              };
              bundle = pkgs.runCommand "${name}-bundle" { } ''
                mkdir -p $out/Contents/{MacOS,Resources}
                cp ${lib.getExe config.package} $out/Contents/MacOS/${name}
                cp ${
                  pkgs.writeText "Info.plist" (lib.generators.toPlist { escape = true; } config.infoPlist)
                } $out/Contents/Info.plist
                echo $out > $out/Contents/Resources/source
              '';
              path = "${homeDirectory}/Applications/${name}.app";
              executable = "${config.path}/Contents/MacOS/${name}";
            };
          }
        )
      );
    };
  };

  config = lib.mkIf (cfg.apps != { }) {
    assertions = [
      (lib.hm.assertions.assertPlatform "atelier.signedApps" pkgs lib.platforms.darwin)
    ];

    home.activation.installSignedApps =
      lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ]
        (
          lib.concatMapStrings (app: ''
            run ${install} ${
              lib.escapeShellArgs [
                app.bundle
                app.path
                cfg.identity
              ]
            } || warnEcho "Could not sign ${app.path}, leaving it as it was"
          '') (lib.attrValues cfg.apps)
        );
  };
}
