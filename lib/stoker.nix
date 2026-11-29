{
  coordinator = "prattle";
  tailnetDomain = "forest-regulus.ts.net";
  adminUsers = [ "vxvf8cpypq@privaterelay.appleid.com" ];
  deployTags = [ "tag:deploy" ];
  repoUrl = "https://github.com/taciturnaxolotl/dots.git";
  agentPort = 7421;
  coordinatorPort = 7420;

  # Agents push every system they build to prattle's attic. stoker appends the
  # store path; ATTIC_TOKEN comes from the agent's environment file. Logging in
  # to a throwaway config dir keeps the token off disk.
  cachePush =
    pkgs:
    pkgs.writeShellApplication {
      name = "stoker-attic-push";
      runtimeInputs = [ pkgs.attic-client ];
      text = ''
        XDG_CONFIG_HOME=$(mktemp -d)
        export XDG_CONFIG_HOME
        trap 'rm -rf "$XDG_CONFIG_HOME"' EXIT
        attic login prattle http://prattle:8091 "$ATTIC_TOKEN" >/dev/null
        attic push prattle:dots "$@"
      '';
    };
}
