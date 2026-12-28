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

    sonarr = {
      enable = true;
      settings-sync.transmission.enable = true;
    };

    radarr = {
      enable = true;
      settings-sync.transmission.enable = true;
    };

    prowlarr = {
      enable = true;
      settings-sync = {
        enable-nixarr-apps = true;
        sonarr.enable = true;
        radarr.enable = true;
      };
    };

    # Its settings-sync posts JSON, which bazarr answers OK and ignores; media-settings.nix connects it.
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

  # ── Recyclarr (TRaSH Guides sync) ─────────────────────────────────────
  services.recyclarr = {
    enable = true;
    configuration = {
      radarr.movies = {
        base_url = "http://localhost:7878";
        api_key._secret = "/storage/.state/nixarr/secrets/radarr.api-key";
        delete_old_custom_formats = true;
        quality_definition.type = "movie";
        quality_profiles = [
          { trash_id = "d1d67249d3890e49bc12e275d989a7e9"; } # HD Bluray + WEB
        ];
      };
      sonarr.tv = {
        base_url = "http://localhost:8989";
        api_key._secret = "/storage/.state/nixarr/secrets/sonarr.api-key";
        delete_old_custom_formats = true;
        quality_definition.type = "series";
        quality_profiles = [
          { trash_id = "72dae194fc92bf828f32cde7744e51a1"; } # WEB-1080p
        ];
      };
    };
  };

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

  # ── Media dashboard + reverse proxy ───────────────────────────────────
  services.caddy = {
    enable = true;
    virtualHosts.":80" = {
      extraConfig = ''
        root * ${./media-dashboard}
        file_server

        handle /jellyfin/* {
          reverse_proxy localhost:8096
        }
        handle /seerr/* {
          reverse_proxy localhost:5055
        }
        handle /sonarr/* {
          reverse_proxy localhost:8989
        }
        handle /radarr/* {
          reverse_proxy localhost:7878
        }
        handle /prowlarr/* {
          reverse_proxy localhost:9696
        }
        handle /bazarr/* {
          reverse_proxy localhost:6767
        }
        handle /transmission/* {
          reverse_proxy localhost:9091
        }
        handle /garage/* {
          reverse_proxy localhost:3902
        }

        # Garage's admin API is loopback-only, and its S3 API rejects anything
        # unsigned (403), so neither is a health check. Expose just the admin
        # /health here; terebithia puts it on s3.dunkirk.sh/_health for the
        # status worker, which only speaks public HTTPS.
        handle /_health {
          rewrite * /health
          reverse_proxy localhost:3903
        }
      '';
    };
  };

  # ── FlareSolverr (Cloudflare bypass for Prowlarr indexers) ───────────
  services.flaresolverr = {
    enable = true;
    port = 8191;
  };
}
