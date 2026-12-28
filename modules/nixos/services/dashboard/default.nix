# A page of links to the apps a machine runs. Each app adds its own tile next to where it is enabled:
#
#   atelier.dashboard.apps.sonarr.port = 8989;
#
# The browser asks each app directly whether it is up, so nothing is proxied or kept running for it.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.atelier.dashboard;
  host = config.networking.hostName;

  # Those in `order` first, then the rest by name.
  ids = lib.filter (id: cfg.apps ? ${id}) cfg.order;
  apps = map (id: cfg.apps.${id} // { inherit id; }) (
    ids ++ lib.subtractLists ids (lib.attrNames cfg.apps)
  );

  iconFile = app: "icons/${app.id}.${lib.last (lib.splitString "." (toString app.icon))}";
  tile = app: ''
    <a href="http://${host}:${toString app.port}/">
      <img src="${iconFile app}" alt="">
      <span class="name">${lib.escapeXML app.name}</span>
    </a>
  '';
in
{
  options.atelier.dashboard = {
    enable = lib.mkEnableOption "a page of links to this machine's apps, on port 80";

    apps = mkOption {
      default = { };
      description = "The tiles.";
      type = types.attrsOf (
        types.submodule (
          { name, ... }:
          {
            options = {
              name = mkOption {
                type = types.str;
                default = lib.toSentenceCase name;
                description = "What to call it.";
              };
              port = mkOption {
                type = types.port;
                description = "Where it listens on this machine.";
              };
              icon = mkOption {
                type = types.path;
                default = ./icons + "/${name}.svg";
                defaultText = "icons/<name>.svg";
                description = "Its picture.";
              };
            };
          }
        )
      );
    };

    order = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "The apps to put first, where they are here. The rest follow by name.";
    };

    favicon = mkOption {
      type = types.path;
      description = "An SVG for the browser tab and home screen.";
    };

    page = mkOption {
      type = types.package;
      readOnly = true;
      description = "The built page, for a look before deploying it.";
      default = pkgs.runCommand "${host}-dashboard" { nativeBuildInputs = [ pkgs.librsvg ]; } ''
        mkdir -p $out/icons
        ${lib.concatMapStrings (app: "cp ${app.icon} $out/${iconFile app}\n") apps}
        cp ${cfg.favicon} $out/favicon.svg
        rsvg-convert --width 116 --height 116 --page-width 180 --page-height 180 --left 32 --top 32 \
          --background-color '#171623' ${cfg.favicon} --output $out/apple-touch-icon.png
        cp ${
          pkgs.replaceVars ./index.html {
            inherit host;
            tiles = lib.concatMapStrings tile apps;
          }
        } $out/index.html
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.caddy = {
      enable = true;
      virtualHosts.":80".extraConfig = ''
        root * ${cfg.page}
        file_server
      '';
    };
  };
}
