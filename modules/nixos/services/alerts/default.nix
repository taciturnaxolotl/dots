# Reports this server's failed units and overdue jobs to infra.dunkirk.sh, which emails about them.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.atelier.alerts;
  isServer = config.atelier.machine.enable && config.atelier.machine.type == "server";

  report = pkgs.writeShellApplication {
    name = "infra-report";
    runtimeInputs = [
      config.systemd.package
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      # A crash-looping unit never counts as failed. On their own lines so an error stops the script.
      failed=$(systemctl list-units --state=failed,auto-restart --output=json)
      timers=$(systemctl list-timers --all --output=json)
      runs=$(systemctl show --property=Id,ActiveState,ExecMainStatus ${
        lib.escapeShellArgs (map (job: "${job}.service") (lib.attrNames cfg.jobs))
      })
      body=$(jq --null-input \
        --arg host ${lib.escapeShellArg config.networking.hostName} \
        --argjson jobs ${lib.escapeShellArg (builtins.toJSON cfg.jobs)} \
        --argjson failed "$failed" --argjson timers "$timers" --arg runs "$runs" \
        --from-file ${./report.jq})

      # infra.dunkirk.sh notices missing reports, so failing here would add nothing.
      curl --silent --show-error --fail --max-time 30 --output /dev/null \
        --header @<(printf 'Authorization: Bearer %s' "$(cat "$CREDENTIALS_DIRECTORY/token")") \
        --json "$body" https://infra.dunkirk.sh/api/report || echo "report not sent" >&2
    '';
  };
in
{
  options.atelier.alerts.jobs = lib.mkOption {
    type = lib.types.attrsOf lib.types.ints.positive;
    default = { };
    example = {
      restic-prune = 192;
    };
    description = "Timers that must fire at least this often, in hours, by unit name.";
  };

  config = lib.mkIf isServer {
    age.secrets.infra-report.file = ../../../../secrets/infra-report.age;

    systemd.services.infra-report = {
      description = "Report failed units to infra.dunkirk.sh";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        LoadCredential = "token:${config.age.secrets.infra-report.path}";
        ExecStart = lib.getExe report;
        TimeoutStartSec = "2min";
      };
    };

    systemd.timers.infra-report = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*:2/5";
        AccuracySec = "10s";
      };
    };
  };
}
