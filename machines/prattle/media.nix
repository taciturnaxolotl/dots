{
  config,
  lib,
  pkgs,
  ...
}:
{
  # ── Nixarr ───────────────────────────────────────────────────────────
  nixarr = {
    enable = true;
    mediaDir = "/storage/media";
    stateDir = "/storage/.state/nixarr";

    vpn = {
      enable = true;
      wgConf = config.age.secrets.protonvpn-wg.path;
      # The default also sends 10.0.0.0/8 to the host, and Proton's gateway is 10.2.0.1.
      exposeOnLAN = false;
      accessibleFrom = [ "192.168.0.0/16" ];
    };

    jellyfin = {
      enable = true;
      api.enable = false;
    };

    seerr.enable = true;
    sonarr.enable = true;
    radarr.enable = true;
    prowlarr.enable = true;
    bazarr.enable = true;

    transmission = {
      enable = true;
      vpn.enable = true;
      peerPort = 51413;
      extraSettings = {
        download-dir = "/storage/torrents";
        incomplete-dir = "/storage/torrents/.incomplete";
        incomplete-dir-enabled = true;
        rpc-host-whitelist-enabled = false;
        peer-limit-global = 1000;
        speed-limit-up-enabled = true;
        speed-limit-up = 2500;
        # Stalled archive torrents would otherwise hold the queue slots ahead of new grabs
        download-queue-enabled = false;
      };
    };
  };

  services.prowlarr.settings.auth.required = "DisabledForLocalAddresses";
  services.radarr.settings.auth.required = "DisabledForLocalAddresses";
  services.sonarr.settings.auth.required = "DisabledForLocalAddresses";

  systemd.services.transmission.serviceConfig = {
    # Radarr/Sonarr need to read downloaded files
    UMask = lib.mkForce "0002";
    # Archive torrents hold ~1000 files each, so the default 1024 runs out
    LimitNOFILE = 65536;
  };

  # ── ProtonVPN port forwarding ─────────────────────────────────────────
  # Proton picks the port and forwards only that one, so its gateway is the real filter.
  systemd.services.wg.serviceConfig.ExecStartPost =
    map
      (
        proto:
        "${pkgs.iproute2}/bin/ip netns exec wg ${pkgs.iptables}/bin/iptables -A INPUT -i wg0 -p ${proto} --dport 1024:65535 -j ACCEPT"
      )
      [
        "tcp"
        "udp"
      ];

  # A lease lasts a minute. Failing to get one usually means something upstream has blackholed the WireGuard flow,
  # which a new source port gets around; on a tunnel that still works, the move does no harm.
  systemd.services.protonvpn-port-forward = {
    description = "Lease a ProtonVPN port for Transmission and keep the tunnel alive";
    bindsTo = [ "transmission.service" ];
    after = [ "transmission.service" ];
    wantedBy = [ "transmission.service" ];
    path = [
      pkgs.gnused
      pkgs.libnatpmp
      pkgs.wireguard-tools
      config.services.transmission.package
    ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
      NetworkNamespacePath = "/run/netns/wg";
      CapabilityBoundingSet = "CAP_NET_ADMIN";
    };
    script = ''
      lease() {
        port=$(natpmpc -g 10.2.0.1 -a 1 0 "$1" 60 2>/dev/null | sed -n 's/^Mapped public port \([0-9]*\) .*/\1/p')
        [ -n "$port" ]
      }

      given=
      while true; do
        if ! lease udp || ! lease tcp; then
          echo "no lease, moving to a new source port"
          wg set wg0 listen-port 0
        elif [ "$port" != "$given" ] &&
          transmission-remote ${config.vpnNamespaces.wg.namespaceAddress}:${toString config.nixarr.transmission.uiPort} --port "$port"; then
          given=$port
          echo "transmission has forwarded port $port"
        fi
        sleep 45
      done
    '';
  };

  # ── Dashboard ─────────────────────────────────────────────────────────
  atelier.dashboard = {
    enable = true;
    # Silveny, from the books whose candy the host is named for.
    favicon = ./silveny.svg;
    order = [
      "jellyfin"
      "seerr"
      "sonarr"
      "radarr"
    ];
  };

  # Cloudflare bypass for Prowlarr's indexers
  services.flaresolverr.enable = true;
}
