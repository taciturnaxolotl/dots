{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.atelier.shell.jj.musubi;
  musubi = lib.getExe pkgs.jj-musubi;
  logDir = "${config.home.homeDirectory}/Library/Logs/musubi";

  # launchd starts agents with a bare PATH; the daemon shells out to ssh and
  # git, and the jj it finds must match the jj-lib musubi links.
  agent = name: label: args: {
    enable = true;
    config = {
      Label = label;
      ProgramArguments = [ musubi ] ++ args;
      EnvironmentVariables = {
        PATH =
          lib.makeBinPath [
            config.programs.jujutsu.package
            config.programs.git.package
          ]
          + ":/usr/bin:/bin";
        # The ssh config wraps fleet hosts in `zmx attach` unless this is set,
        # and a RemoteCommand there makes `ssh beef musubi hub connect` fail.
        ZMX_OFF = "1";
      };
      KeepAlive = true;
      RunAtLoad = true;
      StandardOutPath = "${logDir}/${name}.log";
      StandardErrorPath = "${logDir}/${name}.log";
    };
  };
in
{
  options.atelier.shell.jj.musubi = {
    enable = lib.mkEnableOption "jj-musubi live sync daemon";

    hub = {
      enable = lib.mkEnableOption "the jj-musubi hub on this machine";
      advertise = lib.mkOption {
        type = lib.types.str;
        default = "localhost";
        description = "Host name other machines reach this hub by over ssh.";
      };
    };
  };

  config = lib.mkIf (config.atelier.shell.jj.enable && cfg.enable) {
    home.packages = [ pkgs.jj-musubi ];
    programs.jujutsu.package = pkgs.jujutsu-musubi;

    launchd.agents = {
      musubi-daemon = agent "daemon" "io.github.bos.musubi" [ "daemon" ];
    }
    // lib.optionalAttrs cfg.hub.enable {
      musubi-hub = agent "hub" "io.github.bos.musubi.hub" [
        "hub"
        "--advertise"
        cfg.hub.advertise
      ];
    };

    # launchd drops output silently when the log directory is missing.
    home.file."Library/Logs/musubi/.keep".text = "";
  };
}
