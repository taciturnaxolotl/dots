# Applies atelier.media to freshly installed apps, then checks that it notices what changes afterwards. No network,
# so only indexers built in to Prowlarr, and no Recyclarr. Seerr needs an account made in its setup, and is left out.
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
      imports = [
        ../modules/nixos/services/dashboard
        ../modules/nixos/services/media
      ];
      virtualisation = {
        memorySize = 6144;
        cores = 4;
        diskSize = 8192;
      };
      environment.systemPackages = [ pkgs.sqlite ];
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

      # Only when asked, so the test decides when.
      systemd.timers.media-settings.enable = false;

      atelier.media = {
        enable = true;
        recycleBin = "/media/bin";
        transmissionPort = 9091;
        movies.path = "/media/movies";
        shows.path = "/media/shows";
        flaresolverrUrl = "http://localhost:8191/";
        indexers = {
          Knaben.cloudflare = true;
          TorrentsCSV.priority = 40;
        };
        subtitles = {
          providers = [ "gestdown" ];
          extractAt = "04:30";
        };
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
          trakt = true;
          encoding.EnableTonemapping = true;
        };
      };

      specialisation.typo.configuration.atelier.media.sonarr.settings.naming.renameEpisode = true;
    };

  testScript = ''
    import json

    H = "-H 'X-Api-Key: ${key}'"
    J = "http://localhost:8096"
    CLIENT = 'MediaBrowser Client="test", Device="test", DeviceId="test", Version="1"'


    def put(port, path, body):
        machine.succeed(f"cat > /tmp/body.json <<'EOF'\n{json.dumps(body)}\nEOF")
        machine.succeed(f"curl -sf {H} -X PUT -H 'Content-Type: application/json' -d @/tmp/body.json 'http://localhost:{port}/api/{path}'")


    def get(port, path):
        return json.loads(machine.succeed(f"curl -sf {H} http://localhost:{port}/api/{path}"))


    machine.start()
    for port in (8989, 7878, 9696, 6767, 8096):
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

    with subtest("jellyfin loads its plugins"):
        # Their tasks, since /Plugins calls one Active even when Jellyfin has refused to load it.
        for task in ("TraktSyncLibraryTask", "ExtractSubtitles"):
            machine.wait_until_succeeds(
                f"curl -sf {J}/ScheduledTasks -H 'Authorization: MediaBrowser Token=\"{token}\"' | grep '\"Key\":\"{task}\"' >/dev/null", timeout=300
            )

    with subtest("a diff changes nothing"):
        out = machine.succeed("media-settings diff 2>&1")
        print(out)
        assert "would add indexer Knaben" in out
        assert get(9696, "v1/indexer") == []

    with subtest("apply"):
        print(machine.succeed("media-settings apply 2>&1"))
        for port, folder in ((8989, "/media/shows"), (7878, "/media/movies")):
            assert get(port, "v3/config/mediamanagement")["recycleBin"] == "/media/bin"
            assert get(port, "v3/config/mediamanagement")["recycleBinCleanupDays"] == 7
            assert [f["path"].rstrip("/") for f in get(port, "v3/rootfolder")] == [folder]
            assert sorted(n["name"] for n in get(port, "v3/notification")) == ["Emby / Jellyfin"]
            assert [(c["name"], c["enable"]) for c in get(port, "v3/downloadclient")] == [("Transmission", True)]
        assert get(8989, "v3/config/naming")["renameEpisodes"]
        indexers = {i["definitionName"]: i for i in get(9696, "v1/indexer")}
        assert set(indexers) == {"Knaben", "TorrentsCSV"}, indexers.keys()
        assert indexers["TorrentsCSV"]["priority"] == 40
        assert {a["name"] for a in get(9696, "v1/applications")} == {"Radarr", "Sonarr"}
        proxy = get(9696, "v1/indexerProxy")[0]
        assert indexers["Knaben"]["tags"] == proxy["tags"] != []
        bazarr = json.loads(machine.succeed("curl -sf -H \"X-API-KEY: $(cat /run/bazarr.key)\" http://localhost:6767/api/system/settings"))["general"]
        assert bazarr["use_sonarr"] and bazarr["use_radarr"] and bazarr["enabled_providers"] == ["gestdown"], bazarr
        libraries = json.loads(machine.succeed(f"curl -sf {J}/Library/VirtualFolders -H 'Authorization: MediaBrowser Token=\"{token}\"'"))
        assert {x["Name"]: x["Locations"] for x in libraries} == {"Movies": ["/media/movies"], "Shows": ["/media/shows"]}, libraries

    with subtest("a second run has nothing to do"):
        out = machine.succeed("media-settings diff 2>&1")
        print(out)
        assert "nothing to change" in out

    with subtest("edits made in an app are put back"):
        told = get(8989, "v3/notification")[0]
        assert told["onDownload"] and not told["onGrab"]
        put(8989, f"v3/notification/{told['id']}?forceSave=true", {**told, "onGrab": True, "onDownload": False})
        csv = next(i for i in get(9696, "v1/indexer") if i["definitionName"] == "TorrentsCSV")
        put(9696, f"v1/indexer/{csv['id']}?forceSave=true", {**csv, "priority": 1, "tags": proxy["tags"]})
        out = machine.succeed("media-settings apply 2>&1")
        print(out)
        assert "onDownload False -> True" in out and "priority 1 -> 40" in out
        told = get(8989, "v3/notification")[0]
        assert told["onDownload"] and not told["onGrab"]
        assert next(i for i in get(9696, "v1/indexer") if i["definitionName"] == "TorrentsCSV")["tags"] == []

    with subtest("a changed secret is applied, though the app won't show the old one"):
        auth = f"-H 'Authorization: MediaBrowser Token=\"{token}\"'"
        machine.succeed(f"curl -sf -X POST {auth} '{J}/Auth/Keys?app=second'")
        second = json.loads(machine.succeed(f"curl -sf {auth} {J}/Auth/Keys"))["Items"][0]["AccessToken"]
        machine.succeed(f"printf %s {second} > /run/jellyfin.key")
        assert second not in machine.succeed("media-settings apply 2>&1")
        saved = machine.succeed("sqlite3 $(find /var/lib/sonarr -name sonarr.db | head -1) 'select Settings from Notifications'")
        assert second in saved, saved

    with subtest("a setting the app doesn't know is said to be one"):
        machine.succeed("/run/current-system/specialisation/typo/bin/switch-to-configuration test")
        status, out = machine.execute("media-settings apply 2>&1")
        print(out)
        assert status != 0 and "didn't take renameEpisode" in out
        machine.succeed("/run/booted-system/bin/switch-to-configuration test")

    with subtest("one app being down leaves the rest"):
        machine.succeed("systemctl stop radarr")
        status, out = machine.execute("media-settings diff 2>&1")
        print(out)
        assert status != 0 and "radarr: FAILED" in out and "prowlarr: FAILED" not in out and "sonarr: FAILED" not in out

    with subtest("a plugin jellyfin has updated is left alone"):
        plugins = "/var/lib/jellyfin/plugins"
        machine.succeed("systemctl stop jellyfin", f"mv {plugins}/Trakt_33.0.0.0 {plugins}/Trakt_99.0.0.0", "systemctl start jellyfin")
        machine.succeed(f"test -d {plugins}/Trakt_99.0.0.0")
        machine.fail(f"test -e {plugins}/Trakt_33.0.0.0")
        machine.fail("journalctl -u jellyfin | grep -E \"couldn't install|command not found\"")
  '';
}
