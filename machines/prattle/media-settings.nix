# What the media apps are set to; `atelier.media` (modules/nixos/services/media) applies it.
# Ruddarr isn't here: the app keeps its own webhook in Sonarr and Radarr, with an address it renews daily.
{ config, ... }:
let
  inherit (config.age) secrets;
in
{
  age.secrets = {
    "media/darkpeers".file = ../../secrets/media/darkpeers.age;
    "media/jellyfin".file = ../../secrets/media/jellyfin.age;
    "media/opensubtitles".file = ../../secrets/media/opensubtitles.age;
  };

  atelier.media = {
    enable = true;

    movies.quality = "HD Bluray + WEB";
    shows.quality = "WEB-1080p";
    recycleBin = "/storage/.trash";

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
      providers = [
        "opensubtitlescom"
        # These need no account.
        "gestdown"
        "tvsubtitles"
        "yifysubtitles"
      ];
      # After the backups.
      extractAt = "04:30";
    };

    bazarr.settings.opensubtitlescom = {
      username = "mutate-suffix-tux";
      password._secret = secrets."media/opensubtitles".path;
    };

    jellyfin = {
      apiKeyFile = secrets."media/jellyfin".path;
      scanEvery = 12;
      trakt = true;
      libraries.Videos = {
        type = "homevideos";
        paths = [ "/storage/media/library/videos" ];
      };
      # The P4000 (GP104): vp9 is 8-bit only, no av1, mpeg4 is unreliable. HEVC looks better than H.264 at
      # transcode bitrates.
      encoding = {
        HardwareAccelerationType = "nvenc";
        EnableHardwareEncoding = true;
        EnableEnhancedNvdecDecoder = true;
        EnableTonemapping = true;
        AllowHevcEncoding = true;
        EnableDecodingColorDepth10Vp9 = false;
        HardwareDecodingCodecs = [
          "h264"
          "hevc"
          "mpeg2video"
          "vc1"
          "vp9"
        ];
      };
    };
  };
}
