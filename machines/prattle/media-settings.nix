# What the media apps are set to; `atelier.media` (modules/nixos/services/media.nix) applies it.
{ config, ... }:
let
  inherit (config.age) secrets;
  ruddarr = {
    type = "Webhook";
    settings = {
      url._secret = secrets."media/ruddarr-url".path;
      password._secret = secrets."media/ruddarr-password".path;
    };
  };
in
{
  age.secrets = {
    "media/darkpeers".file = ../../secrets/media/darkpeers.age;
    "media/jellyfin".file = ../../secrets/media/jellyfin.age;
    "media/ruddarr-url".file = ../../secrets/media/ruddarr-url.age;
    "media/ruddarr-password".file = ../../secrets/media/ruddarr-password.age;
  };

  atelier.media = {
    enable = true;

    recycleBin.path = "/storage/.trash";

    # The quality profiles are Recyclarr's.
    movies = {
      path = "/storage/media/library/movies";
      quality = "HD Bluray + WEB";
    };
    shows = {
      path = "/storage/media/library/shows";
      quality = "WEB-1080p";
    };

    indexers = {
      "1337x".cloudflare = true;
      damagnet.cloudflare = true;
      darkpeers = {
        priority = 10;
        apiKeyFile = secrets."media/darkpeers".path;
        settings = {
          "torrentBaseSettings.appMinimumSeeders" = 1;
          single_file_release_use_filename = true;
        };
      };
      extratorrent-st.cloudflare = true;
      eztv.cloudflare = true;
      filemood = { };
      kickasstorrents-ws.cloudflare = true;
      Knaben = { };
      limetorrents = { };
      thepiratebay = { };
      torrentdownload.settings.baseUrl = "https://www.torrentdownload.info/";
      torrentkitty.cloudflare = true;
      TorrentsCSV.enable = false;
      yts = { };
    };

    subtitles = {
      # The ones that need no account.
      providers = [
        "gestdown"
        "tvsubtitles"
        "yifysubtitles"
      ];
      # After the backups. Files already done are skipped.
      extractAt = "04:30";
    };

    sonarr = {
      notifications.Ruddarr = ruddarr;
      settings = {
        mediamanagement.copyUsingHardlinks = true;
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
    };

    radarr = {
      notifications.Ruddarr = ruddarr;
      settings = {
        mediamanagement.copyUsingHardlinks = true;
        naming = {
          renameMovies = false;
          standardMovieFormat = "{Movie Title} ({Release Year}) {Quality Full}";
          movieFolderFormat = "{Movie Title} ({Release Year})";
        };
      };
    };

    jellyfin = {
      url = "http://prattle:8096";
      apiKeyFile = secrets."media/jellyfin".path;
      scanEvery = 12;
      libraries.Videos = {
        type = "homevideos";
        paths = [ "/storage/media/library/videos" ];
      };
    };
  };
}
