{
  pkgs,
  osConfig,
  ...
}:
let
  # Slack's huddle window sits above the normal window level and is sticky;
  # everything else about it looks like a regular window. Poll briefly, since
  # the level is set a beat after the window appears.
  floatSlackOverlay = pkgs.writeShellScript "yabai-float-slack-overlay" ''
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      win=$(${pkgs.yabai}/bin/yabai -m query --windows --window "$YABAI_WINDOW_ID" 2>/dev/null) || exit 0
      if ${pkgs.jq}/bin/jq -e '.level > 0 or ."is-sticky"' >/dev/null <<<"$win"; then
        ${pkgs.jq}/bin/jq -e '."is-floating"' >/dev/null <<<"$win" ||
          ${pkgs.yabai}/bin/yabai -m window "$YABAI_WINDOW_ID" --toggle float
        exit 0
      fi
      sleep 0.1
    done
  '';
in
{
  home = {
    username = "kierank";
    homeDirectory = "/Users/kierank";
    packages = [
      pkgs.libiconv
    ];
    sessionPath = [
      "$HOME/.embedder/bin"
    ];
    sessionVariables = {
      LIBRARY_PATH = "${pkgs.libiconv}/lib";
    };
  };

  atelier.wm.yabai = {
    enable = true;
    config = {
      global = {
        # mouse_follows_focus warps the cursor to the newly focused window.
        # For Dia's level-3 AXSystemDialog overlays (mini player, 1Password
        # popup) the per-rule override is ignored (yabai #1622), so clicking
        # them flung the cursor to a screen corner. Off globally is simplest.
        mouse_follows_focus = false;
        focus_follows_mouse = "autofocus";
      };
      rules = [
        # Dia's floating overlays (1Password / extension popup and the mini
        # player) come in as AXSystemDialog. Unmanage them so yabai leaves
        # them floating instead of trying to tile them. Match on subrole,
        # not title: the title is empty only after creation, so a title="^$"
        # rule misses the window at creation time. Dia's normal windows are
        # AXStandardWindow, so this only catches the overlays.
        "app=\"^Dia$\" subrole=\"^AXSystemDialog$\" manage=off"
        # Route Dia windows by title prefix so a space-2 window doesn't get
        # dragged to space 1 (a blanket app rule would catch every window).
        "app=\"^Dia$\" title=\"^Personal:\" space=1"
        "app=\"^Dia$\" title=\"^Charm\" space=2"
        "app=\"^Dia$\" title=\"^Cedarville\" space=2"
        # Granola's overlay comes in with an empty role/subrole, so a
        # subrole rule (like Dia's above) can't match it. Left managed, the
        # dead AX handle stays in the bsp tree and focus lands on nothing.
        "app=\"^Granola$\" manage=off"
        "app=\"^Slack$\" space=8"
        "app=\"^Vesktop$\" space=7"
        "app=\"^Notion$\" space=9"
        "app=\"^UTM$\" manage=off"
        "app=\"^VMware Fusion$\" manage=off"
        "app=\"^FaceTime$\" manage=off"
        "app=\"^Screen Sharing$\" manage=off"
        "app=\"^Antinote$\" manage=off"
        "app=\"^hw05$\" manage=off"
        "app=\"^Freerouting$\" manage=off"
        "app=\"^KiCad$\" title=\"KiCad Freerouting Plugin\" manage=off"
        "app=\"^drive$\" title=\"SITL\" manage=off"
        "app=\"^Alcove$\" manage=off"
        "app=\"^qemu-system\" manage=off"
        "app=\"^zoom.us$\" manage=off"
        # The LVGL simulator is an SDL window; its binary is just "main",
        # so pin the rule to the title too.
        "app=\"^main$\" title=\"^LVGL Simulator$\" manage=off"
        "app=\"^Finder$\" subrole=\"AXDialog\" manage=off"
        "app=\"^Finder$\" title=\"^Copy$\" manage=off"
        "app=\"^Finder$\" title=\"^Trash$\" manage=off"
        # Mounting a DMG or a drive pops open a Finder window that is transient
        # by nature; tiling it shoves the real layout around. Matches on the
        # posix path, which Finder puts in the title bar thanks to
        # _FXShowPosixPathInTitle in atalanta's system config.
        "app=\"^Finder$\" title=\"^/Volumes/\" manage=off"
      ];
    };
    skhdConfig = builtins.readFile ../../../dots/skhdrc;
    # Slack huddle windows are plain AXStandardWindows with an ordinary
    # "channel - workspace - Slack" title, so no rule can pick them out.
    # What marks them is that Slack raises them above the normal window
    # level and makes them sticky. Catch that after creation instead.
    extraConfig = ''
      yabai -m signal --add label=slack_overlay_float event=window_created app="^Slack$" \
        action="${floatSlackOverlay}"
    '';
  };

  atelier = {
    shell = {
      enable = true;
      jj.musubi.enable = true;
    };
    terminal = {
      ghostty = {
        enable = true;
        windowDecoration = true;
      };
    };
    apps = {
      minicom.enable = true;

      helix = {
        enable = true;
        swift = true;
      };
    };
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
          "b.*"
          "e.*"
        ];
      };

      hosts = {
        # Dynamic zmx sessions per server
        "t.*" = {
          hostname = "100.105.182.50"; # terebithia
        };

        "p.*" = {
          hostname = "100.105.247.54"; # prattle
        };

        "b.*" = {
          hostname = "beef";
        };

        # Regular hosts
        john = {
          hostname = "john.cedarville.edu";
          user = "klukas";
        };

        bandit = {
          hostname = "bandit.labs.overthewire.org";
          port = 2220;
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

        beef = {
          hostname = "beef";
          zmx = true;
        };

        herald = {
          hostname = "herald.dunkirk.sh";
          port = 2223;
        };

        remarkable = {
          hostname = "10.11.99.01";
          user = "root";
          setEnv = {
            TERM = "xterm-256color";
          };
        };

        acm-battlestation = {
          hostname = "163.11.237.224";
          user = "Jacket20";
          identityFile = "~/.ssh/id_ed25519_cedarville";
        };
      };

      extraConfig = ''
        IdentityFile ~/.ssh/id_rsa
      '';
    };
  };

  # adds rex termininfo
  programs.rex.enable = true;

  programs.zsh.shellAliases = {
    claude = "claude --append-system-prompt-file ~/.claude/append-system-prompt.md";
  };

  # Carried over from the hand-written ~/.zprofile home-manager now owns.
  programs.zsh.profileExtra = ''
    source ~/.orbstack/shell/init.zsh 2>/dev/null || :
  '';

  programs.zsh.initContent = ''
    export HYPER_URL="https://hyper.charmcli.dev"
    export PATH="$HOME/.cargo/bin:$PATH"
    export PATH="$PATH:/Users/kierank/Library/Python/3.9/bin"
    export PATH="$PATH:/opt/homebrew/share/android-commandlinetools/platform-tools:/opt/homebrew/share/android-commandlinetools/emulator"

    # MITM proxy management functions
    MITM_SERVICE="Wi-Fi"  # Change to "Ethernet" if needed
    MITM_CERT="$HOME/.mitmproxy/mitmproxy-ca-cert.pem"

    mitmup() {
      # Generate mitmproxy CA certificate if it doesn't exist
      if [ ! -f "$MITM_CERT" ]; then
        echo "Generating mitmproxy CA certificate..."
        (timeout 0.1 mitmproxy --set confdir="$HOME/.mitmproxy" 2>/dev/null; true)
      fi

      networksetup -setwebproxy "$MITM_SERVICE" localhost 8080 &&
      networksetup -setsecurewebproxy "$MITM_SERVICE" localhost 8080 &&
      sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$MITM_CERT" &&
      echo "mitmproxy enabled and cert added"
    }

    mitmdown() {
      networksetup -setwebproxystate "$MITM_SERVICE" off &&
      networksetup -setsecurewebproxystate "$MITM_SERVICE" off &&
      sudo security delete-certificate -c mitmproxy /Library/Keychains/System.keychain &&
      echo "mitmproxy disabled and cert removed"
    }

    mitmstatus() {
    GREEN='\033[0;32m'
    RED='\033[0;31m'
    NC='\033[0m' # No Color

    echo "========== Proxy Status =========="
    for proto in webproxy securewebproxy; do
    proxy_status=$(networksetup -get''${proto} "$MITM_SERVICE")
    enabled=$(echo "$proxy_status" | grep "Enabled: Yes")
    PROTO_UPPER=$(echo "$proto" | tr '[:lower:]' '[:upper:]')
    if [ -n "$enabled" ]; then
    echo -e "''${PROTO_UPPER} : ''${GREEN}ENABLED''${NC}"
    else
    echo -e "''${PROTO_UPPER} : ''${RED}DISABLED''${NC}"
    fi
    echo "$proxy_status" | grep -E "Server:|Port:"
    done

    echo "========== mitmproxy Certificate =========="
    if security find-certificate -c mitmproxy /Library/Keychains/System.keychain > /dev/null 2>&1; then
    echo -e "mitmproxy certificate: ''${GREEN}PRESENT''${NC}"
    else
    echo -e "mitmproxy certificate: ''${RED}NOT PRESENT''${NC}"
    fi

      echo "========== mitmproxy Process =========="
      if pgrep -f mitmproxy > /dev/null; then
        echo -e "mitmproxy process: ''${GREEN}RUNNING''${NC}"
      else
        echo -e "mitmproxy process: ''${RED}NOT RUNNING''${NC}"
      fi
      echo "==========================================="
    }


  '';

  # Let Home Manager install and manage itself
  programs.home-manager.enable = true;

  # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
  home.stateVersion = "23.05";
}
