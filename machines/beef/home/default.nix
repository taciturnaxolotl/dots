{
  pkgs,
  osConfig,
  ...
}:
{
  home = {
    username = "kierank";
    homeDirectory = "/Users/kierank";
    packages = [
      pkgs.libiconv
    ];
    sessionVariables = {
      LIBRARY_PATH = "${pkgs.libiconv}/lib";
    };
  };

  atelier = {
    shell = {
      enable = true;
      jj.musubi = {
        enable = true;
        hub = {
          enable = true;
          advertise = "beef";
        };
      };
    };
    terminal.ghostty = {
      enable = true;
      windowDecoration = true;
    };
    apps.helix.enable = true;
    bore = {
      enable = true;
      authTokenFile = osConfig.age.secrets."bore/auth-token".path;
    };
    pbnj = {
      enable = true;
      host = "https://pbnj.dunkirk.sh";
      authKeyFile = osConfig.age.secrets.pbnj.path;
    };
    ssh = {
      enable = true;
      zmx = {
        enable = true;
        hosts = [
          "t.*"
          "p.*"
          "e.*"
        ];
      };
      hosts = {
        "t.*" = {
          hostname = "100.105.182.50";
        };
        "p.*" = {
          hostname = "100.105.247.54";
        };
        terebithia = {
          hostname = "100.105.182.50";
          zmx = true;
        };
        terebithia-raw = {
          hostname = "terebithia";
        };
        prattle = {
          hostname = "100.105.247.54";
          zmx = true;
        };
        herald = {
          hostname = "herald.dunkirk.sh";
          port = 2223;
        };
      };
      extraConfig = ''
        IdentityFile ~/.ssh/id_rsa
      '';
    };
  };

  programs.zsh.initContent = ''
    export HYPER_URL="https://hyper.charmcli.dev"
    export PATH="$HOME/.cargo/bin:$PATH"
  '';

  # Carried over from the hand-written ~/.zprofile home-manager now owns.
  programs.zsh.profileExtra = ''
    PATH="/Library/Frameworks/Python.framework/Versions/3.14/bin:$PATH"
    eval "$(/opt/homebrew/bin/brew shellenv zsh)"
  '';

  home.stateVersion = "25.05";
}
