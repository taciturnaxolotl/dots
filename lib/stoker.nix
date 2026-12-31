rec {
  coordinator = "prattle";
  tailnetDomain = "forest-regulus.ts.net";
  adminUsers = [ "vxvf8cpypq@privaterelay.appleid.com" ];
  deployTags = [ "tag:deploy" ];
  repoUrl = "https://github.com/taciturnaxolotl/dots.git";
  coordinatorPort = 7420;
  # Full name: macOS does not always apply the tailnet's search domain, so a bare "prattle" can fail there.
  cacheUrl = "http://${coordinator}.${tailnetDomain}:8091";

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
        attic login prattle ${cacheUrl} "$ATTIC_TOKEN" >/dev/null
        attic push prattle:dots "$@"
      '';
    };
}
