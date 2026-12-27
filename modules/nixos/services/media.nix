# What the media apps keep in their own databases, declared once and applied over their APIs by media.py.
#
# The apps themselves, and quality profiles (Recyclarr), are someone else's job. Applying runs on a timer and never
# during activation, so an app being down can't fail a deploy. `media-settings diff` shows what would change.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption mkEnableOption types;
  cfg = config.atelier.media;
  json = pkgs.formats.json { };

  nixarr = config.nixarr.enable or false;
  arrs = [
    "sonarr"
    "radarr"
    "prowlarr"
  ];
  names = arrs ++ [
    "bazarr"
    "seerr"
    "jellyfin"
  ];
  enabled = lib.filter (name: cfg.${name}.enable) names;

  secretFile = types.nullOr types.externalPath;
  settingsOption =
    what:
    mkOption {
      inherit (json) type;
      default = { };
      description = "${what} Any value can be `{ _secret = \"/path\"; }` to be read from that file.";
    };

  app =
    name: port: extra:
    {
      enable = mkOption {
        type = types.bool;
        default = config.services.${name}.enable || (nixarr && config.nixarr.${name}.enable);
        defaultText = "whether the app runs on this machine";
        description = "Whether to apply ${name}'s settings.";
      };
      url = mkOption {
        type = types.str;
        default = "http://127.0.0.1:${toString port}";
        description = "Where ${name} answers.";
      };
      apiKeyFile = mkOption {
        type = secretFile;
        default =
          if nixarr && name != "jellyfin" then "${config.nixarr.stateDir}/secrets/${name}.api-key" else null;
        defaultText = "the key nixarr writes out, when it is used";
        description = "File holding ${name}'s API key.";
      };
    }
    // extra;

  arr =
    name: port:
    app name port {
      settings = settingsOption "${name}'s settings pages by their API names, such as `naming.renameEpisodes`.";
      notifications = mkOption {
        default = { };
        description = "${name}'s connections, by name.";
        type = types.attrsOf (
          types.submodule {
            options = {
              type = mkOption {
                type = types.str;
                example = "Webhook";
                description = "The kind of connection, by its API name.";
              };
              events = mkOption {
                type = types.listOf (types.strMatching "on[A-Z].*");
                default = [ ];
                description = "What to notify about.";
              };
              settings = settingsOption "The connection's fields.";
            };
          }
        );
      };
    };

  library = what: {
    path = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Where ${what} live: the arr's root folder, Seerr's default and Jellyfin's library.";
    };
    quality = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "The quality profile requests use. It must exist already, as one from Recyclarr does.";
    };
  };

  url = lib.match "(https?)://([^:/]+):([0-9]+).*" cfg.jellyfin.url;

  # --- the options above, in the apps' terms -----------------------------------------------------------------------

  flaresolverrTag = "flaresolver";
  ticks = seconds: seconds * 10000000;
  clock =
    time:
    let
      part = map lib.toIntBase10 (lib.splitString ":" time);
    in
    ticks (lib.elemAt part 0 * 3600 + lib.elemAt part 1 * 60);

  arrPlan = name: version: folder: mediaKind: {
    kind = "arr";
    inherit version;
    settings = lib.recursiveUpdate (lib.optionalAttrs (mediaKind && cfg.recycleBin != null) {
      mediamanagement = {
        recycleBin = cfg.recycleBin.path;
        recycleBinCleanupDays = cfg.recycleBin.days;
      };
    }) cfg.${name}.settings;
    rootFolders = lib.optional (folder != null) folder;
    notification = lib.mapAttrsToList (
      title: n:
      {
        name = title;
        schema = n.type;
        fields = n.settings;
      }
      // lib.genAttrs n.events (_: true)
    ) cfg.${name}.notifications;
  };

  plan = {
    sonarr = arrPlan "sonarr" "v3" cfg.shows.path true;
    radarr = arrPlan "radarr" "v3" cfg.movies.path true;
    prowlarr = arrPlan "prowlarr" "v1" null false // {
      indexerProxy = lib.optional (cfg.flaresolverrUrl != null) {
        name = "FlareSolverr";
        schema = "FlareSolverr";
        tags = [ flaresolverrTag ];
        fields.host = cfg.flaresolverrUrl;
      };
      indexer = lib.mapAttrsToList (
        definition: i:
        {
          schema = definition;
          inherit (i) enable priority syncProfile;
          fields = i.settings // lib.optionalAttrs (i.apiKeyFile != null) { apikey._secret = i.apiKeyFile; };
        }
        // lib.optionalAttrs (i.name != null) { inherit (i) name; }
        // lib.optionalAttrs i.cloudflare { tags = [ flaresolverrTag ]; }
      ) cfg.indexers;
    };

    seerr = {
      kind = "seerr";
      servers =
        lib.genAttrs
          (lib.filter (name: cfg.${name}.enable) [
            "radarr"
            "sonarr"
          ])
          (
            name:
            let
              media = if name == "radarr" then cfg.movies else cfg.shows;
              both =
                key: value:
                lib.optionalAttrs (value != null) (
                  { "active${key}" = value; } // lib.optionalAttrs (name == "sonarr") { "activeAnime${key}" = value; }
                );
            in
            {
              inherit (cfg.${name}) url;
              apiKey._secret = cfg.${name}.apiKeyFile;
              settings =
                both "Directory" media.path
                // both "ProfileName" media.quality
                // (cfg.seerr.settings.${name} or { });
            }
          );
    };

    bazarr = {
      kind = "bazarr";
      inherit (cfg.subtitles) languages;
      settings = lib.recursiveUpdate (
        {
          general = {
            use_sonarr = cfg.sonarr.enable;
            use_radarr = cfg.radarr.enable;
            enabled_providers = cfg.subtitles.providers;
          };
        }
        //
          lib.genAttrs
            (lib.filter (name: cfg.${name}.enable) [
              "radarr"
              "sonarr"
            ])
            (
              name:
              let
                at = lib.match "(https?)://([^:/]+):([0-9]+).*" cfg.${name}.url;
              in
              {
                ip = lib.elemAt at 1;
                port = lib.toInt (lib.elemAt at 2);
                apikey._secret = cfg.${name}.apiKeyFile;
              }
            )
      ) cfg.bazarr.settings;
    };

    jellyfin = {
      kind = "jellyfin";
      libraries = cfg.jellyfin.libraries;
      tasks =
        lib.optionalAttrs (cfg.jellyfin.scanEvery != null) {
          RefreshLibrary = [
            {
              Type = "IntervalTrigger";
              IntervalTicks = ticks (cfg.jellyfin.scanEvery * 3600);
            }
          ];
        }
        // lib.optionalAttrs (cfg.subtitles.extractAt != null) {
          ExtractSubtitles = [
            {
              Type = "DailyTrigger";
              TimeOfDayTicks = clock cfg.subtitles.extractAt;
            }
          ];
        }
        // cfg.jellyfin.tasks;
    };
  };

  # --- secrets: each file becomes a systemd credential, and its place in the plan the credential's name --------------

  isSecret = v: lib.isAttrs v && v ? _secret;
  credential = path: "secret-${builtins.substring 0 16 (builtins.hashString "sha256" path)}";
  walk =
    onSecret: v:
    if isSecret v then
      onSecret v._secret
    else if lib.isAttrs v then
      lib.mapAttrs (_: walk onSecret) v
    else if lib.isList v then
      map (walk onSecret) v
    else
      v;
  secretsIn =
    v:
    if isSecret v then
      [ v._secret ]
    else if lib.isAttrs v then
      lib.concatMap secretsIn (lib.attrValues v)
    else if lib.isList v then
      lib.concatMap secretsIn v
    else
      [ ];

  wanted = lib.genAttrs enabled (
    name:
    plan.${name}
    // {
      inherit (cfg.${name}) url;
      inherit (cfg) prune;
      apiKey._secret = cfg.${name}.apiKeyFile;
    }
  );
  file = json.generate "media-settings.json" (walk (path: { _secret = credential path; }) wanted);
  credentials = map (path: "${credential path}:${path}") (lib.unique (secretsIn wanted));

  apply = pkgs.writers.writePython3Bin "media-settings-apply" {
    flakeIgnore = [ "E501" ];
  } ./media.py;

  cli = pkgs.writeShellApplication {
    name = "media-settings";
    text = ''
      case "''${1:-}" in
        diff | apply) ;;
        *)
          echo "usage: media-settings diff|apply" >&2
          exit 2
          ;;
      esac
      [ "$(id -u)" = 0 ] || exec sudo "$0" "$@"
      if [ "$1" = diff ]; then
        exec systemd-run --quiet --pipe --wait --collect ${
          lib.concatMapStringsSep " " (c: "-p LoadCredential=${lib.escapeShellArg c}") credentials
        } ${lib.getExe apply} ${file} --dry-run
      fi
      since=$(date +%s)
      status=0
      systemctl start media-settings.service || status=$?
      journalctl -u media-settings.service -o cat --no-pager --since "@$since"
      exit "$status"
    '';
  };
in
{
  options.atelier.media = {
    enable = mkEnableOption "the media apps' declared settings";

    recycleBin = mkOption {
      default = null;
      description = "Where Sonarr and Radarr put what they delete, and for how long.";
      type = types.nullOr (
        types.submodule {
          options = {
            path = mkOption {
              type = types.path;
              description = "Must be writable by both.";
            };
            days = mkOption {
              type = types.ints.unsigned;
              default = 7;
              description = "Days before it is emptied; 0 for never.";
            };
          };
        }
      );
    };

    movies = library "films";
    shows = library "shows";

    indexers = mkOption {
      default = { };
      description = "Prowlarr's indexers, by definition: the name in the site's Prowlarr definition file.";
      type = types.attrsOf (
        types.submodule {
          options = {
            enable = mkOption {
              type = types.bool;
              default = true;
              description = "Whether to search it.";
            };
            name = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "What to call it, when not by the definition's own name.";
            };
            cloudflare = mkOption {
              type = types.bool;
              default = false;
              description = "Reach it through FlareSolverr.";
            };
            priority = mkOption {
              type = types.ints.between 1 50;
              default = 25;
              description = "Lower is preferred.";
            };
            syncProfile = mkOption {
              type = types.str;
              default = "Standard";
              description = "Prowlarr's sync profile for it.";
            };
            apiKeyFile = mkOption {
              type = secretFile;
              default = null;
              description = "File holding the site's API key.";
            };
            settings = settingsOption "The definition's other fields.";
          };
        }
      );
    };

    flaresolverrUrl = mkOption {
      type = types.nullOr types.str;
      default =
        if config.services.flaresolverr.enable then
          "http://localhost:${toString config.services.flaresolverr.port}/"
        else
          null;
      defaultText = "this machine's FlareSolverr, if it runs one";
      description = "FlareSolverr, for indexers with `cloudflare` set.";
    };

    subtitles = {
      languages = mkOption {
        type = types.listOf (types.strMatching "[a-z]{2}");
        default = [ "en" ];
        description = "What Bazarr looks for, as two letter codes.";
      };
      providers = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Where Bazarr looks. A provider's account goes under `bazarr.settings`.";
      };
      extractAt = mkOption {
        type = types.nullOr (types.strMatching "([01][0-9]|2[0-3]):[0-5][0-9]");
        default = null;
        example = "04:30";
        description = "When Jellyfin's Subtitle Extract plugin goes through the library each day.";
      };
    };

    prune = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Remove indexers, proxies and notifications that were declared here once and no longer are. Anything
        added by hand in an app is never removed.
      '';
    };

    sonarr = arr "sonarr" 8989;
    radarr = arr "radarr" 7878;
    prowlarr = arr "prowlarr" 9696;
    bazarr = app "bazarr" 6767 { settings = settingsOption "Bazarr's config.yaml, by section."; };
    seerr = app "seerr" 5055 {
      settings = settingsOption "Fields of Seerr's `sonarr` and `radarr` servers, whose first connection is made in its setup.";
    };
    jellyfin = app "jellyfin" 8096 {
      libraries = mkOption {
        default = { };
        description = "Libraries besides the ones `movies.path` and `shows.path` make.";
        type = types.attrsOf (
          types.submodule {
            options = {
              type = mkOption {
                type = types.enum [
                  "movies"
                  "tvshows"
                  "homevideos"
                  "music"
                  "musicvideos"
                  "books"
                  "boxsets"
                  "mixed"
                ];
                description = "What Jellyfin takes its content for.";
              };
              paths = mkOption {
                type = types.nonEmptyListOf types.path;
                description = "The folders in it.";
              };
            };
          }
        );
      };
      scanEvery = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        example = 12;
        description = "Hours between library scans.";
      };
      tasks = mkOption {
        type = types.attrsOf (types.listOf json.type);
        default = { };
        description = "Other scheduled tasks' triggers, by task key and as the API writes them.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions =
      map (name: {
        assertion = cfg.${name}.apiKeyFile != null;
        message = "atelier.media.${name}.apiKeyFile must be set to apply ${name}'s settings.";
      }) enabled
      ++ [
        {
          assertion = cfg.flaresolverrUrl != null || !lib.any (i: i.cloudflare) (lib.attrValues cfg.indexers);
          message = "atelier.media.indexers uses `cloudflare`, which needs services.flaresolverr or atelier.media.flaresolverrUrl.";
        }
        {
          assertion = !cfg.jellyfin.enable || url != null;
          message = "atelier.media.jellyfin.url must be like http://host:port.";
        }
      ];

    atelier.media = {
      jellyfin.libraries = lib.mkMerge [
        (lib.mkIf (cfg.movies.path != null) {
          Movies = {
            type = "movies";
            paths = [ cfg.movies.path ];
          };
        })
        (lib.mkIf (cfg.shows.path != null) {
          Shows = {
            type = "tvshows";
            paths = [ cfg.shows.path ];
          };
        })
      ];
    }
    // lib.genAttrs [ "sonarr" "radarr" ] (name: {
      # New files show up in Jellyfin without waiting for a scan.
      notifications."Emby / Jellyfin" = lib.mkIf cfg.jellyfin.enable {
        type = "MediaBrowser";
        events = [
          "onApplicationUpdate"
          "onDownload"
          "onGrab"
          "onRename"
          "onUpgrade"
        ]
        ++ (
          if name == "sonarr" then
            [
              "onEpisodeFileDelete"
              "onEpisodeFileDeleteForUpgrade"
              "onImportComplete"
              "onSeriesAdd"
              "onSeriesDelete"
            ]
          else
            [
              "onMovieDelete"
              "onMovieFileDelete"
              "onMovieFileDeleteForUpgrade"
            ]
        );
        settings = {
          useSsl = lib.elemAt url 0 == "https";
          host = lib.elemAt url 1;
          port = lib.toInt (lib.elemAt url 2);
          updateLibrary = true;
          apiKey._secret = cfg.jellyfin.apiKeyFile;
        };
      };
    });

    environment.systemPackages = [ cli ];

    systemd.services.media-settings = {
      description = "Apply the media apps' declared settings";
      # nixarr writes each app's key out in a unit of its own, once the app is up.
      after = map (
        name: if nixarr && name != "jellyfin" then "${name}-api.service" else "${name}.service"
      ) enabled;
      wants = lib.optionals nixarr (map (name: "${name}-api.service") (lib.remove "jellyfin" enabled));
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe apply} ${file}";
        DynamicUser = true;
        StateDirectory = "media-settings";
        LoadCredential = credentials;
        CapabilityBoundingSet = "";
        PrivateDevices = true;
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
        SystemCallFilter = [ "@system-service" ];
      };
    };

    systemd.timers.media-settings = {
      wantedBy = [ "timers.target" ];
      # A change is applied two minutes after its deploy, out of activation's way.
      restartTriggers = [
        file
        apply
      ];
      timerConfig = {
        OnActiveSec = "2min";
        OnCalendar = "05:30";
      };
    };
  };
}
