{
  config,
  lib,
  pkgs,
  ...
}:
let
  vpnNamespace = config.vpnNamespaces.wg;
  transmissionRpc = "http://${vpnNamespace.namespaceAddress}:${toString config.nixarr.transmission.uiPort}/transmission/rpc";
  protonGateway = "10.2.0.1";
in
{
  # ── Nixarr ───────────────────────────────────────────────────────────
  nixarr = {
    enable = true;
    mediaDir = "/storage/media";
    stateDir = "/storage/.state/nixarr";

    vpn = {
      enable = true;
      wgConf = config.age.secrets.protonvpn-wg.path;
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

    bazarr = {
      enable = true;
      settings-sync = {
        sonarr.enable = true;
        radarr.enable = true;
      };
    };

    transmission = {
      enable = true;
      vpn.enable = true;
      peerPort = 51413;
      extraAllowedIps = [
        "192.168.15.0/24"
        "100.64.0.0/10"
      ];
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
  # A failed lease means the tunnel is dead; a new source port revives it when
  # something upstream has blackholed the old WireGuard flow.
  systemd.services.protonvpn-port-forward = {
    description = "Lease a ProtonVPN port for Transmission and keep the tunnel alive";
    bindsTo = [ "transmission.service" ];
    after = [ "transmission.service" ];
    wantedBy = [ "transmission.service" ];
    path = with pkgs; [
      curl
      gawk
      gnugrep
      iproute2
      iptables
      libnatpmp
      wireguard-tools
    ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
      NetworkNamespacePath = "/run/netns/wg";
      CapabilityBoundingSet = [
        "CAP_NET_ADMIN"
        "CAP_NET_RAW"
      ];
    };
    script = ''
      # 10.0.0.0/8 routes back to the host in this namespace, so pin the gateway to wg0
      ip route replace ${protonGateway}/32 dev wg0

      # Proton only forwards the port it leased us, so its gateway is the real filter
      for proto in tcp udp; do
        rule="INPUT -i wg0 -p $proto --dport 1024:65535 -j ACCEPT"
        iptables -C $rule 2>/dev/null || iptables -A $rule
      done

      lease() {
        natpmpc -g ${protonGateway} -a 1 0 "$1" 60 2>/dev/null \
          | awk '/Mapped public port/ { port = $4 } END { print port; exit !port }'
      }

      announce() {
        session=$(curl -s -m 10 ${transmissionRpc} | grep -o 'X-Transmission-Session-Id: [^<]*')
        curl -s -m 10 ${transmissionRpc} -H "$session" \
          --data "{\"method\":\"session-set\",\"arguments\":{\"peer-port\":$1}}" \
          | grep -q '"result":"success"'
      }

      current=
      while true; do
        if lease udp >/dev/null && port=$(lease tcp); then
          if [ "$port" != "$current" ] && announce "$port"; then
            current=$port
            echo "transmission now listening on forwarded port $port"
          fi
        else
          source_port=$((RANDOM % 20000 + 40000))
          echo "tunnel is quiet, moving to source port $source_port"
          wg set wg0 listen-port "$source_port"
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
