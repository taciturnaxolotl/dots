{
  inputs,
  pkgs,
  config,
  ...
}:
{
  imports = [
    ../../modules/nixos/nix-cache.nix
    ./home-manager.nix
    (inputs.import-tree ../../modules/shared)
    ../../modules/darwin/defaults.nix
  ];

  # shorter connect timeouts
  nix.settings = {
    connect-timeout = 5;
    download-attempts = 3;
  };

  networking.hostName = "atalanta";
  networking.localHostName = "atalanta";

  atelier.machine = {
    enable = true;
    type = "client";
    tailscaleHost = "atalanta";
  };

  # Homebrew casks managed declaratively
  homebrew = {
    enable = true;
    casks = [
      "orbstack"
    ];
  };

  # Install packages
  # Darwin-only packages live here rather than the shared linux overlay.
  nixpkgs.overlays = [
    (final: prev: { gp-menubar = prev.callPackage ../../packages/gp-menubar.nix { }; })
  ];

  environment.systemPackages = [
    pkgs.gp-menubar
    # nix stuff
    pkgs.nixd
    pkgs.nil
    pkgs.nixfmt
    inputs.agenix.packages.aarch64-darwin.default
    # dev_langs
    pkgs.nodejs_22
    pkgs.unstable.bun
    pkgs.python3
    pkgs.go
    pkgs.gopls
    pkgs.gotools
    pkgs.go-tools
    pkgs.cargo
    pkgs.jdk
    pkgs.ruby
    pkgs.cmake
    pkgs.unstable.biome
    pkgs.unstable.apktool
    pkgs.prisma
    pkgs.unstable.zola
    pkgs.mill
    pkgs.clang-tools
    pkgs.ninja
    # security
    pkgs.unstable.metasploit
    pkgs.feroxbuster
    pkgs.seclists
    pkgs.sqlmap
    # tools
    pkgs.calc
    pkgs.nh
    pkgs.vhs
    inputs.soapdump.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];

  age.secrets = {
    wakatime = {
      file = ../../secrets/wakatime.age;
      path = "/Users/kierank/.wakatime.cfg";
      owner = "kierank";
    };
    bluesky = {
      file = ../../secrets/bluesky.age;
      owner = "kierank";
    };
    "bore/auth-token" = {
      file = ../../secrets/bore/auth-token.age;
      owner = "kierank";
    };
    pbnj = {
      file = ../../secrets/pbnj.age;
      owner = "kierank";
    };
    smb-kierank = {
      file = ../../secrets/smb-kierank.age;
      owner = "kierank";
    };
  };

  # yabai needs root to inject its scripting addition on every Dock restart.
  # Without this rule that injection waits for a password nobody is there to
  # type, and every command that touches spaces quietly stops working. The old
  # activation script never ran: nix-darwin only executes the activation steps
  # it knows by name.
  security.sudo.extraConfig = ''
    kierank ALL=(root) NOPASSWD: ${pkgs.yabai}/bin/yabai --load-sa
  '';

  # Finder window titles carry the full posix path. The yabai rule that keeps
  # mounted volumes (DMGs, USB drives) out of the tiling tree matches on
  # "^/Volumes/", so this has to stay on for that rule to fire.
  system.defaults.finder._FXShowPosixPathInTitle = true;

  power.sleep = {
    computer = 1;
    display = 1;
    harddisk = 10;
  };

  # CedarPrint is found over wide-area DNS-SD, which starts by asking for
  # b._dns-sd._udp.cedarville.edu. Tailscale never forwards that: forwarder.go
  # NXDOMAINs anything matching {b,db,r,dr,lb}._dns-sd._udp. to save phone
  # battery. Scoping just those labels to campus DNS restores discovery and
  # leaves the rest of cedarville.edu on the split route to prattle.
  environment.etc."resolver/_dns-sd._udp.cedarville.edu".text = ''
    nameserver 163.11.75.113
    nameserver 163.11.75.119
  '';

  # GP Relay menu bar applet: launch at login, keep alive.
  launchd.user.agents.gp-relay = {
    serviceConfig = {
      Label = "sh.dunkirk.gp-relay";
      ProgramArguments = [ "${pkgs.gp-menubar}/Applications/GP Relay.app/Contents/MacOS/gp-menubar" ];
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Interactive";
    };
  };

  # Upsert the prattle NAS password into the login keychain at login (user
  # session, so the keychain is unlocked) for prompt-free Finder connects.
  launchd.user.agents.smb-keychain = {
    serviceConfig = {
      Label = "sh.dunkirk.smb-keychain";
      ProgramArguments = [
        "${pkgs.writeShellScript "smb-keychain" ''
          pw=$(cat ${config.age.secrets.smb-kierank.path}) || exit 0
          /usr/bin/security add-internet-password \
            -U -a kierank -s prattle -r "smb " -D "network password" \
            -l "prattle" -w "$pw" \
            "$HOME/Library/Keychains/login.keychain-db"
        ''}"
      ];
      RunAtLoad = true;
    };
  };

  system.stateVersion = 4;
}
