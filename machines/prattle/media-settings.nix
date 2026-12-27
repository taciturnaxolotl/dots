# The settings Sonarr, Radarr, Prowlarr, Bazarr, Seerr and Jellyfin keep in their own databases, which neither
# nixarr nor `services.<arr>.settings` reaches. media-settings.py applies them daily and after every change here.
#
# One owner each: nixarr has Prowlarr's apps and the Transmission client, Recyclarr the quality profiles and
# custom formats, this the rest. Undeclared items are logged and left alone, so removing one here doesn't delete it.
{
  config,
  pkgs,
  ...
}:
let
  secrets = "/storage/.state/nixarr/secrets";
  library = "/storage/media/library";
  local = port: "http://127.0.0.1:${toString port}";
  secret = name: { _secret = name; };
  apps = [
    "bazarr"
    "prowlarr"
    "radarr"
    "seerr"
    "sonarr"
  ];
  apiUnits = map (app: "${app}-api.service") apps;

  mediaManagement = {
    recycleBin = "/storage/.trash";
    recycleBinCleanupDays = 7;
    copyUsingHardlinks = true;
  };

  jellyfinNotification =
    events:
    {
      name = "Emby / Jellyfin";
      schema = "MediaBrowser";
      fields = {
        host = "prattle";
        port = 8096;
        updateLibrary = true;
        apiKey = secret "JELLYFIN_API_KEY";
      };
    }
    // pkgs.lib.genAttrs events (_: true);

  ruddarr = app: {
    name = "Ruddarr";
    schema = "Webhook";
    fields = {
      url = secret "${app}_RUDDARR_URL";
      password = secret "${app}_RUDDARR_PASSWORD";
    };
  };

  # A site behind Cloudflare goes through the FlareSolverr proxy, which works by tag.
  public = name: schema: { inherit name schema; };
  behindCloudflare = name: schema: public name schema // { tags = [ "flaresolver" ]; };

  hours = n: n * 3600 * 10000000;

  settings = {
    sonarr = {
      kind = "arr";
      version = "v3";
      url = local 8989;
      rootFolders = [ "${library}/shows" ];
      settings = {
        mediamanagement = mediaManagement;
        naming = {
          renameEpisodes = false;
          standardEpisodeFormat = "{Series Title} - S{season:00}E{episode:00} - {Episode Title} {Quality Full}";
          dailyEpisodeFormat = "{Series Title} - {Air-Date} - {Episode Title} {Quality Full}";
          animeEpisodeFormat = "{Series Title} - S{season:00}E{episode:00} - {Episode Title} {Quality Full}";
          seriesFolderFormat = "{Series Title}";
          seasonFolderFormat = "Season {season}";
          specialsFolderFormat = "Specials";
        };
      };
      notification = [
        (jellyfinNotification [
          "onApplicationUpdate"
          "onDownload"
          "onEpisodeFileDelete"
          "onEpisodeFileDeleteForUpgrade"
          "onGrab"
          "onImportComplete"
          "onRename"
          "onSeriesAdd"
          "onSeriesDelete"
          "onUpgrade"
        ])
        (ruddarr "SONARR")
      ];
    };

    radarr = {
      kind = "arr";
      version = "v3";
      url = local 7878;
      rootFolders = [ "${library}/movies" ];
      settings = {
        mediamanagement = mediaManagement;
        naming = {
          renameMovies = false;
          standardMovieFormat = "{Movie Title} ({Release Year}) {Quality Full}";
          movieFolderFormat = "{Movie Title} ({Release Year})";
        };
      };
      notification = [
        (jellyfinNotification [
          "onApplicationUpdate"
          "onDownload"
          "onGrab"
          "onMovieDelete"
          "onMovieFileDelete"
          "onMovieFileDeleteForUpgrade"
          "onRename"
          "onUpgrade"
        ])
        (ruddarr "RADARR")
      ];
    };

    prowlarr = {
      kind = "arr";
      version = "v1";
      url = local 9696;
      indexerProxy = [
        {
          name = "FlareSolverr";
          schema = "FlareSolverr";
          tags = [ "flaresolver" ];
          fields = {
            host = "http://localhost:${toString config.services.flaresolverr.port}/";
            requestTimeout = 60;
          };
        }
      ];
      indexer =
        map
          (
            indexer:
            {
              enable = true;
              appProfileId = 1;
              priority = 25;
            }
            // indexer
          )
          [
            (behindCloudflare "1337x" "1337x")
            (behindCloudflare "DaMagNet" "damagnet")
            (
              public "Darkpeers (API)" "darkpeers"
              // {
                priority = 10;
                fields = {
                  apikey = secret "DARKPEERS_API_KEY";
                  "torrentBaseSettings.appMinimumSeeders" = 1;
                  single_file_release_use_filename = true;
                };
              }
            )
            (behindCloudflare "ExtraTorrent.st" "extratorrent-st")
            (behindCloudflare "EZTV" "eztv")
            (public "FileMood" "filemood")
            (behindCloudflare "kickasstorrents.ws" "kickasstorrents-ws")
            (public "Knaben" "Knaben")
            (public "LimeTorrents" "limetorrents")
            (public "The Pirate Bay" "thepiratebay")
            (
              public "TorrentDownload" "torrentdownload"
              // {
                fields.baseUrl = "https://www.torrentdownload.info/";
              }
            )
            (behindCloudflare "TorrentKitty" "torrentkitty")
            (public "TorrentsCSV" "TorrentsCSV" // { enable = false; })
            (public "YTS" "yts")
          ];
    };

    # Requests use the profiles Recyclarr keeps up. The first connection to each server is made in Seerr's setup.
    seerr = {
      kind = "seerr";
      url = local 5055;
      servers = {
        radarr = {
          url = local 7878;
          settings = {
            activeProfileName = "HD Bluray + WEB";
            activeDirectory = "${library}/movies";
          };
        };
        sonarr = {
          url = local 8989;
          settings = {
            activeProfileName = "WEB-1080p";
            activeAnimeProfileName = "WEB-1080p";
            activeDirectory = "${library}/shows";
            activeAnimeDirectory = "${library}/shows";
          };
        };
      };
    };

    bazarr = {
      kind = "bazarr";
      url = local 6767;
      settings = {
        general = {
          use_sonarr = true;
          use_radarr = true;
          # The ones that need no account.
          enabled_providers = [
            "gestdown"
            "tvsubtitles"
            "yifysubtitles"
          ];
        };
        sonarr = {
          ip = "127.0.0.1";
          port = 8989;
          apikey = secret "sonarr.api-key";
        };
        radarr = {
          ip = "127.0.0.1";
          port = 7878;
          apikey = secret "radarr.api-key";
        };
      };
      languages = [ "en" ];
      profile = {
        name = "English";
        cutoff = null;
        items = [
          {
            id = 1;
            language = "en";
            forced = "False";
            hi = "False";
            audio_exclude = "False";
            audio_only_include = "False";
          }
        ];
        mustContain = [ ];
        mustNotContain = [ ];
        originalFormat = null;
        tag = null;
      };
    };

    jellyfin = {
      kind = "jellyfin";
      url = local 8096;
      libraries = {
        Movies = {
          type = "movies";
          paths = [ "${library}/movies" ];
        };
        Shows = {
          type = "tvshows";
          paths = [ "${library}/shows" ];
        };
        Videos = {
          type = "homevideos";
          paths = [ "${library}/videos" ];
        };
      };
      tasks = {
        RefreshLibrary = [
          {
            Type = "IntervalTrigger";
            IntervalTicks = hours 12;
          }
        ];
        # Files already extracted are skipped, so only the first night reads the whole library. After the backups.
        ExtractSubtitles = [
          {
            Type = "DailyTrigger";
            TimeOfDayTicks = hours 9 / 2;
          }
        ];
      };
    };
  };

  file = (pkgs.formats.json { }).generate "media-settings.json" settings;
in
{
  age.secrets.media-settings.file = ../../secrets/media-settings.age;

  systemd.services.media-settings = {
    description = "Apply the media apps' declared settings";
    # These write each app's key out once it is up.
    after = apiUnits;
    wants = apiUnits;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.python3}/bin/python3 ${./media-settings.py} ${file}";
      DynamicUser = true;
      LoadCredential = [
        "env:${config.age.secrets.media-settings.path}"
      ]
      ++ map (app: "${app}.api-key:${secrets}/${app}.api-key") apps;
    };
  };

  # Only ever started by its timer: a failure here must not roll back a deploy.
  systemd.timers.media-settings = {
    wantedBy = [ "timers.target" ];
    restartTriggers = [
      file
      ./media-settings.py
    ];
    timerConfig = {
      OnActiveSec = "2min";
      OnCalendar = "05:30";
    };
  };
}
