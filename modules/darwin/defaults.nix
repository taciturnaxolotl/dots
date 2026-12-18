{
  pkgs,
  lib,
  config,
  ...
}:
{
  # Common nix-darwin settings for all macOS machines

  nixpkgs = {
    hostPlatform = "aarch64-darwin";
    config.allowUnfree = true;
  };

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # disable channels if we arent using them
  nix.channel.enable = lib.mkIf config.nix.enable false;

  # Nix installation management (only when nix-darwin manages nix)
  # Machines using Determinate Nix should set nix.enable = false
  # pinned past the October 2026 Lix advisory; `latest` is still 2.95
  nix.package = lib.mkIf config.nix.enable pkgs.lixPackageSets.lix_2_96.lix;

  nix.gc = lib.mkIf config.nix.enable {
    automatic = true;
    interval = {
      Weekday = 0;
      Hour = 2;
      Minute = 0;
    };
    options = "--delete-older-than 14d";
  };
  nix.optimise.automatic = lib.mkIf config.nix.enable true;

  users.users.kierank = {
    name = "kierank";
    home = "/Users/kierank";
  };

  system.primaryUser = "kierank";

  ids.gids.nixbld = 350;

  programs.direnv.enable = true;

  # Disable system /etc/zshrc to avoid double compinit.
  # Home-manager handles history, direnv, completion, and keybindings.
  environment.etc."zshrc".enable = false;

  age.identityPaths = [
    "/Users/kierank/.ssh/id_rsa"
  ];

  # Allow using Apple Watch or Touch ID for sudo
  security.pam.services.sudo_local.touchIdAuth = true;
  security.pam.services.sudo_local.watchIdAuth = true;

  # lock down ssh
  services.openssh.extraConfig = ''
    PasswordAuthentication no
    KbdInteractiveAuthentication no
  '';
  networking.applicationFirewall = {
    enable = true;
    enableStealthMode = true;
  };

  # spotlight exclusions; editing the plist needs Full Disk Access
  system.activationScripts.postActivation.text =
    let
      home = config.users.users.${config.system.primaryUser}.home;
      excluded = map (p: "${home}/${p}") [
        "code"
        "dots"
        "go"
        "bcd"
      ];
    in
    ''
      /usr/bin/mdutil -i on / >/dev/null || true
      /usr/bin/mdutil -i off /nix >/dev/null 2>&1 || true

      plist=/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist
      pb=/usr/libexec/PlistBuddy
      if [ -r "$plist" ]; then
        $pb -c "Print :Exclusions" "$plist" >/dev/null 2>&1 || $pb -c "Add :Exclusions array" "$plist"
        changed=
        for p in ${lib.escapeShellArgs excluded}; do
          [ -e "$p" ] || continue
          if ! $pb -c "Print :Exclusions" "$plist" | sed 's/^ *//' | grep -qxF "$p"; then
            $pb -c "Add :Exclusions:0 string $p" "$plist"
            changed=1
          fi
        done
        [ -n "$changed" ] && /usr/bin/killall mds 2>/dev/null || true
      else
        echo "spotlight: can't read $plist, give the terminal Full Disk Access" >&2
      fi
    '';

  # Common macOS defaults
  system.defaults = {
    dock = {
      persistent-apps = [ ];
      tilesize = 47;
      mru-spaces = false;
      show-recents = false;
      autohide = true;
      showhidden = true;
      autohide-delay = 0.0;
      autohide-time-modifier = 0.0;
      magnification = true;
      largesize = 52;
    };

    finder = {
      FXPreferredViewStyle = "Nlsv";
      AppleShowAllExtensions = true;
      ShowPathbar = true;
      ShowStatusBar = false;
      FXDefaultSearchScope = "SCcf";
      _FXShowPosixPathInTitle = true;
      FXEnableExtensionChangeWarning = false;
    };

    trackpad = {
      Clicking = true;
      TrackpadRightClick = true;
    };

    NSGlobalDomain = {
      NSNavPanelExpandedStateForSaveMode = true;
      NSNavPanelExpandedStateForSaveMode2 = true;
      "com.apple.trackpad.scaling" = 0.875;
      AppleInterfaceStyle = "Dark";
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      ApplePressAndHoldEnabled = false;
    };

    LaunchServices.LSQuarantine = false;
    loginwindow.GuestEnabled = false;

    CustomSystemPreferences = {
      "com.apple.DiskArbitration.diskarbitrationd" = {
        DADisableEjectNotification = true;
      };
    };

    CustomUserPreferences = {
      "com.apple.ImageCapture" = {
        disableHotPlug = true;
      };
      "com.apple.menuextra.clock" = {
        FlashDateSeparators = false;
        ShowDate = 0;
        ShowDayOfWeek = true;
      };
      "NSGlobalDomain" = {
        AppleIconAppearanceCustomTintColor = "0.358236 0.479976 0.941252 0.780139";
        AppleIconAppearanceTintColor = "Other";
        NSColorSimulateHardwareAccent = 1;
        NSColorSimulatedHardwareEnclosureNumber = 7;
        NSStatusItemSpacing = 12;
        NSStatusItemSelectionPadding = 12;
      };
      "com.apple.screencapture" = {
        disable-shadow = true;
        location = "~/Downloads";
        type = "png";
      };
      "com.apple.finder" = {
        SidebarShowingiCloudDesktop = false;
        ShowRecentTags = false;
        ShowExternalHardDrivesOnDesktop = true;
        ShowHardDrivesOnDesktop = false;
        ShowRemovableMediaOnDesktop = true;
        NewWindowTarget = "PfHm";
      };
      "com.apple.driver.AppleBluetoothMultitouch.mouse" = {
        MouseButtonMode = "TwoButton";
      };
      "company.thebrowser.dia" = {
        currentAppIconName = "candy";
        displayPageTitleInURLBarEnabled = false;
        toolbarShowFullURLsEnabledPreference = true;
        openExternalLinksInLittleBrowserEnabled = false;
        optionCommandClickLittleArcEntryPointEnabled = false;
        globalLittleBrowserHotkeyEnabled = false;
        disableShiftClickToOpenLinksInModal = true;
        # AI off, as far as local prefs allow (no master switch exists)
        askOnPageEnabled = false;
        enablePageContentExtraction = false;
        gptSiteSearchEnabled = false;
        arcMaxAutoOptInEnabled = false;
        tidyTabsEnabled = false;
        renameDownloadsEnabled = false;
        renamePinnedTabsEnabled = false;
        shouldShareUsageData = false;
        transientFeatureFlagOverrides = lib.concatStringsSep "|" (
          lib.mapAttrsToList (k: v: "${k}=${if builtins.isBool v then lib.boolToString v else toString v}") (
            import ./dia-flags.nix
          )
        );
      };
      "com.apple.WindowManager" = {
        EnableTiledWindowMargins = false;
      };
      "com.apple.desktopservices" = {
        DSDontWriteNetworkStores = true;
        DSDontWriteUSBStores = true;
      };
      "com.apple.AdLib" = {
        allowApplePersonalizedAdvertising = false;
      };
      "com.apple.SoftwareUpdate" = {
        AutomaticCheckEnabled = true;
        ScheduleFrequency = 1;
        AutomaticDownload = 1;
        CriticalUpdateInstall = 1;
      };
      "com.apple.symbolichotkeys" = {
        AppleSymbolicHotKeys = {
          "30" = {
            enabled = true;
            value = {
              parameters = [
                52
                21
                1703936
              ];
              type = "standard";
            };
          };
          "31" = {
            enabled = true;
            value = {
              parameters = [
                52
                21
                1179648
              ];
              type = "standard";
            };
          };
          "28" = {
            enabled = true;
            value = {
              parameters = [
                51
                20
                1703936
              ];
              type = "standard";
            };
          };
          "29" = {
            enabled = true;
            value = {
              parameters = [
                51
                20
                1179648
              ];
              type = "standard";
            };
          };
          "64" = {
            enabled = false;
            value = {
              parameters = [
                32
                49
                1048576
              ];
              type = "standard";
            };
          };
          "65" = {
            enabled = false;
            value = {
              parameters = [
                32
                49
                1572864
              ];
              type = "standard";
            };
          };
        };
      };
    };
  };
}
