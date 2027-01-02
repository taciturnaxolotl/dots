# What the media apps keep in their own databases, declared once and applied over their APIs by media.py.
#
# It runs on a timer and never during activation, so an app being down can't fail a deploy. The apps themselves are
# nixarr's or nixpkgs' job. `media-settings diff` shows what would change.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.atelier.media;
  json = pkgs.formats.json { };
  nixarr = config.nixarr.enable or false;

  # The TRaSH guides' quality profiles by name, and the ids Recyclarr knows them by.
  trash = lib.genAttrs [ "radarr" "sonarr" ] (
    app:
    let
      dir = "${pkgs.trash-guides}/docs/json/${app}/quality-profiles";
    in
    lib.mapAttrs' (
      file: _:
      let
        profile = lib.importJSON "${dir}/${file}";
      in
      lib.nameValuePair profile.name profile.trash_id
    ) (builtins.readDir dir)
  );

  ports = {
    sonarr = 8989;
    radarr = 7878;
    prowlarr = 9696;
    bazarr = 6767;
    seerr = 5055;
    jellyfin = 8096;
  };
  arrs = lib.filter (name: cfg.${name}.enable) [
    "radarr"
    "sonarr"
  ];
  enabled = lib.filter (name: cfg.${name}.enable) (lib.attrNames ports);
  libraryOf = {
    radarr = cfg.movies;
    sonarr = cfg.shows;
  };

  url = name: "http://127.0.0.1:${toString cfg.${name}.port}";
  secret = path: { _secret = path; };
  key = name: secret cfg.${name}.apiKeyFile;

  secretFile = types.nullOr types.externalPath;
  freeform =
    what:
    mkOption {
      inherit (json) type;
      default = { };
      description = "${what} A value can be `{ _secret = \"/path\"; }` to be read from that file.";
    };
  app =
    name: extra:
    {
      enable = mkOption {
        type = types.bool;
        default = config.services.${name}.enable || (nixarr && config.nixarr.${name}.enable);
        defaultText = "whether the app runs on this machine";
        description = "Whether to apply ${name}'s settings.";
      };
      port = mkOption {
        type = types.port;
        default = if nixarr then config.nixarr.${name}.port else ports.${name};
        defaultText = "nixarr's, or ${toString ports.${name}}";
        description = "Where ${name} listens on this machine.";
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

  library = what: folder: profiles: {
    path = mkOption {
      type = types.nullOr types.path;
      default = if nixarr then "${config.nixarr.mediaDir}/library/${folder}" else null;
      defaultText = "nixarr's library";
      description = "Where ${what} live, for the arr, Seerr and Jellyfin alike.";
    };
    quality = mkOption {
      type = types.nullOr (types.enum (lib.attrNames profiles));
      default = null;
      description = "The TRaSH guides' quality profile to get them in. Recyclarr keeps it up to date, and Seerr's requests use it.";
    };
  };

  # --- the options, in the apps' terms ------------------------------------------------------------------------------

  flaresolverrTag = "flaresolver";
  # Jellyfin counts in tenths of a microsecond.
  ticks = seconds: seconds * 10000000;
  clock =
    time:
    let
      part = map lib.toIntBase10 (lib.splitString ":" time);
    in
    ticks (lib.elemAt part 0 * 3600 + lib.elemAt part 1 * 60);

  arrPlan = name: {
    settings = lib.recursiveUpdate (lib.optionalAttrs (cfg.recycleBin != null) {
      mediamanagement = {
        recycleBin = cfg.recycleBin;
        recycleBinCleanupDays = 7;
      };
    }) cfg.${name}.settings;
    rootFolder = libraryOf.${name}.path;
    downloadclient = lib.optionalAttrs (cfg.transmissionPort != null) {
      Transmission = {
        schema = "Transmission";
        enable = true;
        fields = {
          host = "localhost";
          port = cfg.transmissionPort;
        };
      };
    };
    notification = lib.optionalAttrs cfg.jellyfin.enable {
      # New files show up without waiting for a scan.
      "Emby / Jellyfin" = {
        schema = "MediaBrowser";
        events = [
          "onDownload"
          "onRename"
          "onUpgrade"
        ]
        ++ {
          sonarr = [
            "onEpisodeFileDelete"
            "onEpisodeFileDeleteForUpgrade"
            "onImportComplete"
            "onSeriesAdd"
            "onSeriesDelete"
          ];
          radarr = [
            "onMovieDelete"
            "onMovieFileDelete"
            "onMovieFileDeleteForUpgrade"
          ];
        }
        .${name};
        fields = {
          host = "127.0.0.1";
          port = cfg.jellyfin.port;
          updateLibrary = true;
          apiKey = key "jellyfin";
        };
      };
    };
  };

  plan = {
    sonarr = arrPlan "sonarr";
    radarr = arrPlan "radarr";

    prowlarr = {
      applications = lib.listToAttrs (
        map (
          name:
          lib.nameValuePair (lib.toSentenceCase name) {
            schema = lib.toSentenceCase name;
            syncLevel = "fullSync";
            fields = {
              prowlarrUrl = url "prowlarr";
              baseUrl = url name;
              apiKey = key name;
            };
          }
        ) arrs
      );
      indexerProxy = lib.optionalAttrs (cfg.flaresolverrUrl != null) {
        FlareSolverr = {
          schema = "FlareSolverr";
          tags = [ flaresolverrTag ];
          fields.host = cfg.flaresolverrUrl;
        };
      };
      indexer = lib.mapAttrs (_: i: {
        inherit (i) enable priority;
        tags = lib.optional i.cloudflare flaresolverrTag;
        fields = i.settings // lib.optionalAttrs (i.apiKeyFile != null) { apikey = secret i.apiKeyFile; };
      }) cfg.indexers;
    };

    seerr = lib.genAttrs arrs (
      name:
      let
        both =
          field: value:
          lib.optionalAttrs (value != null) (
            {
              "active${field}" = value;
            }
            // lib.optionalAttrs (name == "sonarr") { "activeAnime${field}" = value; }
          );
      in
      both "Directory" libraryOf.${name}.path // both "ProfileName" libraryOf.${name}.quality
    );

    bazarr = {
      inherit (cfg.subtitles) languages;
      settings = lib.recursiveUpdate (
        {
          general = {
            use_sonarr = cfg.sonarr.enable;
            use_radarr = cfg.radarr.enable;
            enabled_providers = cfg.subtitles.providers;
          };
        }
        // lib.genAttrs arrs (name: {
          ip = "127.0.0.1";
          inherit (cfg.${name}) port;
          apikey = key name;
        })
      ) cfg.bazarr.settings;
    };

    jellyfin = {
      libraries =
        lib.optionalAttrs (cfg.movies.path != null) {
          Movies = {
            type = "movies";
            paths = [ cfg.movies.path ];
          };
        }
        // lib.optionalAttrs (cfg.shows.path != null) {
          Shows = {
            type = "tvshows";
            paths = [ cfg.shows.path ];
          };
        }
        // cfg.jellyfin.libraries;
      inherit (cfg.jellyfin) encoding;
      plugins = lib.optionalAttrs extracts { "Subtitle Extract".ExtractionDuringLibraryScan = true; };
      tasks =
        lib.optionalAttrs (cfg.jellyfin.scanEvery != null) {
          RefreshLibrary = {
            Type = "IntervalTrigger";
            IntervalTicks = ticks (cfg.jellyfin.scanEvery * 3600);
          };
        }
        // lib.optionalAttrs extracts {
          ExtractSubtitles = {
            Type = "DailyTrigger";
            TimeOfDayTicks = clock cfg.subtitles.extractAt;
          };
        };
    };
  };

  wanted = lib.genAttrs enabled (name: {
    url = url name;
    apiKey = key name;
    plan = plan.${name};
  });
  file = json.generate "media-settings.json" wanted;
  secrets = lib.unique (map (s: s._secret) (lib.collect (s: s ? _secret) wanted));

  # nixarr's units that wait for an app and write its key out, and where to. That folder is one credential: systemd
  # names each file in it as `credential` does, and a key missing from it is only that app's failure.
  keyUnits = lib.optionals nixarr (map (name: "${name}-api") (lib.remove "jellyfin" enabled));
  keyFolder = "${config.nixarr.stateDir}/secrets";
  isNixarrs = path: nixarr && dirOf path == keyFolder;
  credential = path: "${lib.replaceStrings [ "/" ] [ "_" ] path}:${path}";

  # --- Jellyfin's plugins -------------------------------------------------------------------------------------------

  extracts = cfg.jellyfin.enable && cfg.subtitles.extractAt != null;
  fetchPlugin =
    slug: version: hash:
    pkgs.fetchzip {
      pname = "jellyfin-plugin-${slug}";
      inherit version hash;
      url = "https://repo.jellyfin.org/files/plugin/${slug}/${slug}_${version}.zip";
      stripRoot = false;
    };
  plugins =
    lib.optionalAttrs extracts {
      "Subtitle Extract" =
        fetchPlugin "subtitle-extract" "8.0.0.0"
          "sha256-38CrbKSjizHNSkQ2IrcWcQE1YeUfVN0ZZsjCDhV0/CM=";
    }
    // lib.optionalAttrs (cfg.jellyfin.enable && cfg.jellyfin.trakt) {
      Trakt = fetchPlugin "trakt" "33.0.0.0" "sha256-tRee0QFRJ9zViJxBZaW4CwSL83v1PaZqMEml/XVPMhc=";
    };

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
      exec systemctl start --verbose "media-settings@$1.service"
    '';
  };
in
{
  options.atelier.media = {
    enable = lib.mkEnableOption "the media apps' declared settings";

    movies = library "films" "movies" trash.radarr;
    shows = library "shows" "shows" trash.sonarr;

    recycleBin = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "Where Sonarr and Radarr keep what they delete for a week. Both must be able to write to it.";
    };

    indexers = mkOption {
      default = { };
      description = "Prowlarr's indexers, by definition: the name of the site's Prowlarr definition file.";
      type = types.attrsOf (
        types.submodule {
          options = {
            enable = mkOption {
              type = types.bool;
              default = true;
              description = "Whether to search it.";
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
            apiKeyFile = mkOption {
              type = secretFile;
              default = null;
              description = "File holding the site's API key.";
            };
            settings = freeform "The definition's other fields.";
          };
        }
      );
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
        description = ''
          Pull subtitles out of new files as Jellyfin finds them, and out of any left over at this time each day.
          Doing it on the first play means a wait while a big file is read through. Uses the Subtitle Extract plugin.
        '';
      };
    };

    transmissionPort = mkOption {
      type = types.nullOr types.port;
      default =
        if nixarr && config.nixarr.transmission.enable then config.nixarr.transmission.uiPort else null;
      defaultText = "nixarr's Transmission, when it is used";
      description = "Transmission on this machine, for Sonarr and Radarr to download with.";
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

    sonarr = app "sonarr" {
      settings = freeform "Its settings pages by their API names, such as `naming.renameEpisodes`.";
    };
    radarr = app "radarr" {
      settings = freeform "Its settings pages by their API names, such as `naming.renameMovies`.";
    };
    prowlarr = app "prowlarr" { };
    bazarr = app "bazarr" { settings = freeform "Its config.yaml, by section."; };
    # The first connection to each arr is made in Seerr's own setup.
    seerr = app "seerr" { };
    jellyfin = app "jellyfin" {
      libraries = mkOption {
        default = { };
        description = "Libraries besides `movies` and `shows`.";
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
      trakt = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Install the Trakt plugin, which sends what is watched and, unless turned off there, what is in the library.
          An administrator links each user's account on the plugin's page in Jellyfin, which keeps the tokens.
          Turning this off doesn't remove the plugin.
        '';
      };
      encoding = freeform "Transcoding settings, by the names in encoding.xml. Others keep what Jellyfin has.";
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
          message = "atelier.media.indexers uses `cloudflare`, which needs services.flaresolverr.";
        }
      ];

    environment.systemPackages = [ cli ];

    atelier.dashboard.apps =
      lib.genAttrs enabled (name: {
        inherit (cfg.${name}) port;
      })
      // lib.optionalAttrs (cfg.transmissionPort != null) { transmission.port = cfg.transmissionPort; };

    systemd.services = {
      "media-settings@" = {
        description = "Media apps' declared settings (%i)";
        after = [
          "recyclarr.service"
        ]
        ++ map (name: "${name}.service") (enabled ++ keyUnits);
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe apply} ${file} %i";
          DynamicUser = true;
          LoadCredential = map credential (
            lib.optional nixarr keyFolder ++ lib.filter (path: !isNixarrs path) secrets
          );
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

      # Starts an app that was stopped, for its key; a diff doesn't.
      "media-settings@apply" = {
        overrideStrategy = "asDropin";
        wants = map (name: "${name}.service") keyUnits;
      };

      # Installed only if missing, as Jellyfin updates its own plugins. One that fails doesn't keep Jellyfin down.
      jellyfin.preStart = lib.mkIf (plugins != { }) (
        ''
          data=${lib.escapeShellArg config.services.jellyfin.dataDir}
          install_plugin() {
            local have=("$data/plugins/$1_"*)
            if [ -e "''${have[0]}" ]; then return; fi
            # Moved into place whole, so a copy cut short is tried again.
            rm -rf "$data/.plugin-staging" &&
              mkdir -p "$data/plugins" "$data/.plugin-staging" &&
              install -m664 -t "$data/.plugin-staging" "$3"/* &&
              mv -T "$data/.plugin-staging" "$data/plugins/$1_$2"
          }
        ''
        + lib.concatStrings (
          lib.mapAttrsToList (name: plugin: ''
            install_plugin ${
              lib.escapeShellArgs [
                name
                plugin.version
                plugin
              ]
            } || echo "couldn't install the ${name} plugin" >&2
          '') plugins
        )
      );
    }
    # Waiting for an app that never answers would otherwise have no end, and a deploy must not be what waits.
    // lib.genAttrs keyUnits (_: {
      restartIfChanged = false;
      serviceConfig.TimeoutStartSec = "5min";
    })
    # nixarr's own version of this runs while activating, where a busy database once rolled back a whole deploy.
    //
      lib.genAttrs
        (lib.optionals nixarr [
          "prowlarr-sync-config"
          "radarr-sync-config"
          "sonarr-sync-config"
        ])
        (_: {
          enable = false;
        });

    systemd.timers = {
      media-settings = {
        wantedBy = [ "timers.target" ];
        # A change is applied two minutes after its deploy, out of activation's way.
        restartTriggers = [
          file
          apply
        ];
        timerConfig = {
          Unit = "media-settings@apply.service";
          OnActiveSec = "2min";
          OnCalendar = "05:30";
        };
      };
      # So a newly picked profile is there by then.
      recyclarr = lib.mkIf config.services.recyclarr.enable {
        restartTriggers = [ (builtins.toJSON config.services.recyclarr.configuration) ];
        timerConfig = {
          OnActiveSec = "1min";
          AccuracySec = "1s";
          RandomizedDelaySec = lib.mkForce 0;
        };
      };
    };

    services.recyclarr =
      let
        instance = name: kind: {
          # Recyclarr files what it has made under this address, so it stays as it was.
          base_url = "http://localhost:${toString cfg.${name}.port}";
          api_key = key name;
          delete_old_custom_formats = true;
          quality_definition.type = kind;
          quality_profiles = [
            {
              trash_id = trash.${name}.${libraryOf.${name}.quality};
              # Said too, so a rename upstream can't leave Seerr looking for the old one.
              name = libraryOf.${name}.quality;
            }
          ];
        };
        has = name: cfg.${name}.enable && libraryOf.${name}.quality != null;
      in
      lib.mkIf (has "radarr" || has "sonarr") {
        enable = true;
        configuration = {
          radarr = lib.mkIf (has "radarr") { movies = instance "radarr" "movie"; };
          sonarr = lib.mkIf (has "sonarr") { tv = instance "sonarr" "series"; };
        };
      };
  };
}
