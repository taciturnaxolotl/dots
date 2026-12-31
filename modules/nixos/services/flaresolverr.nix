# Stops FlareSolverr's browser from opening private addresses, since pear feeds it URLs from strangers.
{ config, lib, ... }:
let
  uid = 972;
  chain = "FLARESOLVERR-OUT";
  jump = "OUTPUT -m owner --uid-owner ${toString uid} -j ${chain}";
  reject = iptables: lib.concatMapStrings (range: "${iptables} -A ${chain} -d ${range} -j REJECT\n");
in
{
  config = lib.mkIf config.services.flaresolverr.enable {
    # DynamicUser adopts this user, which gives the rules a fixed uid to match.
    users.users.flaresolverr = {
      isSystemUser = true;
      group = "flaresolverr";
      inherit uid;
    };
    users.groups.flaresolverr.gid = uid;

    systemd.services.flaresolverr = {
      requires = [ "firewall.service" ];
      after = [ "firewall.service" ];
    };

    networking.firewall = {
      extraCommands = ''
        ip46tables -N ${chain} 2>/dev/null || true
        ip46tables -F ${chain}
        ip46tables -A ${chain} -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
        ip46tables -A ${chain} -p udp --dport 53 -j RETURN
        ip46tables -A ${chain} -p tcp --dport 53 -j RETURN
      ''
      + reject "iptables" [
        "10.0.0.0/8"
        "100.64.0.0/10" # tailnet
        "163.11.0.0/16" # Cedarville
        "169.254.0.0/16"
        "172.16.0.0/12"
        "192.168.0.0/16"
      ]
      + reject "ip6tables" [
        "fc00::/7"
        "fe80::/10"
      ]
      + ''
        # chromedriver and Chrome talk over random high ports
        ip46tables -A ${chain} -o lo -p tcp --dport 32768:60999 -j RETURN
        ip46tables -A ${chain} -o lo -j REJECT
        ip46tables -I ${jump}
      '';
      extraStopCommands = "ip46tables -D ${jump} 2>/dev/null || true";
    };
  };
}
