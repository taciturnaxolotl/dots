# Applies atelier.media to freshly installed apps, twice, then takes something away. No network, so only indexers
# built in to Prowlarr. Seerr needs an account made in its setup, and is left out.
{ lib, ... }:
let
  key = "0123456789abcdef0123456789abcdef";
  arr = name: {
    enable = true;
    settings.auth = {
      method = "External";
      required = "DisabledForLocalAddresses";
    };
    environmentFiles = [ (builtins.toFile "${name}.env" "${lib.toUpper name}__AUTH__APIKEY=${key}") ];
  };
in
{
  name = "media";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../modules/nixos/services/media.nix ];
      virtualisation = {
        memorySize = 6144;
        cores = 4;
        diskSize = 8192;
      };
      environment.systemPackages = [ pkgs.jq ];
      environment.etc.key.text = key;
      systemd.tmpfiles.rules = [
        "d /media 0777 root root -"
        "d /media/movies 0777 root root -"
        "d /media/shows 0777 root root -"
        "d /media/bin 0777 root root -"
      ];

      services = {
        sonarr = arr "sonarr";
        radarr = arr "radarr";
        prowlarr = arr "prowlarr";
        bazarr.enable = true;
        jellyfin.enable = true;
      };

      # Prowlarr won't save a proxy it can't reach.
      systemd.services.fake-flaresolverr = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart =
          pkgs.writers.writePython3 "fake-flaresolverr" { flakeIgnore = [ "E501" ]; }
            ''
              import http.server
              import json


              class Handler(http.server.BaseHTTPRequestHandler):
                  def do_POST(self):
                      self.rfile.read(int(self.headers["Content-Length"] or 0))
                      solution = {"url": "http://localhost", "status": 200, "headers": {}, "response": "", "cookies": [], "userAgent": "test"}
                      body = json.dumps({"status": "ok", "message": "", "startTimestamp": 0, "endTimestamp": 0, "version": "3.0.0", "solution": solution}).encode()
                      self.send_response(200)
                      self.send_header("Content-Type", "application/json")
                      self.send_header("Content-Length", str(len(body)))
                      self.end_headers()
                      self.wfile.write(body)

                  do_GET = do_POST


              http.server.HTTPServer(("127.0.0.1", 8191), Handler).serve_forever()
            '';
      };

      # Only when asked, so the test decides when.
      systemd.timers.media-settings.enable = false;

      atelier.media = {
        enable = true;
        recycleBin = {
          path = "/media/bin";
          days = 3;
        };
        movies.path = "/media/movies";
        shows.path = "/media/shows";
        flaresolverrUrl = "http://localhost:8191/";
        indexers = {
          Knaben.cloudflare = true;
          TorrentsCSV.priority = 40;
        };
        subtitles.providers = [ "gestdown" ];
        sonarr = {
          apiKeyFile = "/etc/key";
          settings.naming.renameEpisodes = true;
        };
        radarr.apiKeyFile = "/etc/key";
        prowlarr.apiKeyFile = "/etc/key";
        bazarr.apiKeyFile = "/run/bazarr.key";
        jellyfin = {
          apiKeyFile = "/run/jellyfin.key";
          scanEvery = 6;
        };
      };

      specialisation.fewer.configuration.atelier.media = {
        prune = true;
        indexers = lib.mkForce { Knaben.cloudflare = true; };
      };
    };

  testScript = ''
    import json

    H = "-H 'X-Api-Key: ${key}'"
    J = "http://localhost:8096"
    CLIENT = 'MediaBrowser Client="test", Device="test", DeviceId="test", Version="1"'


    def get(port, path):
        return json.loads(machine.succeed(f"curl -sf {H} http://localhost:{port}/api/{path}"))


    machine.start()
    for port in (8989, 7878, 9696, 6767, 8096, 8191):
        machine.wait_for_open_port(port, timeout=300)

    with subtest("keys"):
        machine.wait_until_succeeds("find /var/lib/bazarr -name config.yaml | grep -q .")
        machine.wait_until_succeeds(
            "f=$(find /var/lib/bazarr -name config.yaml | head -1); awk '/^auth:/{a=1} a&&/ apikey:/{print $2; exit}' $f | tr -d \"'\" > /run/bazarr.key; test -s /run/bazarr.key"
        )
        machine.wait_until_succeeds(f"curl -sf {J}/Startup/User", timeout=300)
        machine.succeed(f"curl -sf -X POST {J}/Startup/User -H 'Content-Type: application/json' -d '{{\"Name\":\"root\",\"Password\":\"root\"}}'")
        machine.succeed(f"curl -sf -X POST {J}/Startup/Complete")
        token = json.loads(
            machine.succeed(f"curl -sf {J}/Users/AuthenticateByName -H 'Authorization: {CLIENT}' -H 'Content-Type: application/json' -d '{{\"Username\":\"root\",\"Pw\":\"root\"}}'")
        )["AccessToken"]
        machine.succeed(f"printf %s {token} > /run/jellyfin.key")

    with subtest("a diff changes nothing"):
        out = machine.succeed("media-settings diff")
        print(out)
        assert "would add indexer Knaben" in out
        assert get(9696, "v1/indexer") == []

    with subtest("apply"):
        print(machine.succeed("media-settings apply"))
        for port, folder in ((8989, "/media/shows"), (7878, "/media/movies")):
            assert get(port, "v3/config/mediamanagement")["recycleBin"] == "/media/bin"
            assert get(port, "v3/config/mediamanagement")["recycleBinCleanupDays"] == 3
            assert [f["path"].rstrip("/") for f in get(port, "v3/rootfolder")] == [folder]
            assert [n["name"] for n in get(port, "v3/notification")] == ["Emby / Jellyfin"]
        assert get(8989, "v3/config/naming")["renameEpisodes"]
        indexers = {i["definitionName"]: i for i in get(9696, "v1/indexer")}
        assert set(indexers) == {"Knaben", "TorrentsCSV"}, indexers.keys()
        assert indexers["TorrentsCSV"]["priority"] == 40
        proxy = get(9696, "v1/indexerProxy")[0]
        assert indexers["Knaben"]["tags"] == proxy["tags"] != []
        bazarr = json.loads(machine.succeed("curl -sf -H \"X-API-KEY: $(cat /run/bazarr.key)\" http://localhost:6767/api/system/settings"))["general"]
        assert bazarr["use_sonarr"] and bazarr["use_radarr"] and bazarr["enabled_providers"] == ["gestdown"], bazarr
        libraries = json.loads(machine.succeed(f"curl -sf {J}/Library/VirtualFolders -H 'Authorization: MediaBrowser Token=\"{token}\"'"))
        assert {x["Name"]: x["Locations"] for x in libraries} == {"Movies": ["/media/movies"], "Shows": ["/media/shows"]}, libraries

    with subtest("a second run has nothing to do"):
        out = machine.succeed("media-settings diff")
        print(out)
        assert "nothing to change" in out

    with subtest("pruning takes only what was declared"):
        made = get(9696, "v1/indexer/schema")
        extra = next(s for s in made if s["definitionName"] not in ("Knaben", "TorrentsCSV") and s["privacy"] == "public")
        extra.update(name="By hand", enable=False, appProfileId=1)
        machine.succeed(f"cat > /tmp/extra.json <<'EOF'\n{json.dumps(extra)}\nEOF")
        machine.succeed(f"curl -sf {H} -H 'Content-Type: application/json' -d @/tmp/extra.json 'http://localhost:9696/api/v1/indexer?forceSave=true'")
        print(machine.succeed("/run/current-system/specialisation/fewer/sw/bin/media-settings diff"))
        machine.succeed("/run/current-system/specialisation/fewer/bin/switch-to-configuration test")
        print(machine.succeed("media-settings apply"))
        assert {i["name"] for i in get(9696, "v1/indexer")} == {"Knaben", "By hand"}

    with subtest("one app being down leaves the rest"):
        machine.succeed("systemctl stop radarr")
        status, out = machine.execute("media-settings diff 2>&1")
        print(out)
        assert status != 0 and "radarr: FAILED" in out and "prowlarr: FAILED" not in out
  '';
}
