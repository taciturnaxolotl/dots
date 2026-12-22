{
  inputs,
  lib,
  config,
  pkgs,
  ...
}:
let
  tangledPkgs = inputs.tangled.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  imports = [
    ./disk-config.nix
    ./home-manager.nix

    (inputs.import-tree ../../modules/shared)
    (inputs.import-tree ../../modules/nixos)
  ];

  nixpkgs = {
    hostPlatform = "x86_64-linux";
    config = {
      allowUnfree = true;
      permittedInsecurePackages = [ "pnpm-9.15.9" ];
    };
  };

  nix = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "kierank"
      ];
    };
    channel.enable = false;
    optimise.automatic = true;
  };

  time.timeZone = "America/New_York";

  environment.systemPackages = with pkgs; [
    # core
    coreutils
    ghostty.terminfo
    screen
    bc
    jq
    psmisc
    smartmontools
    nvme-cli
    # cli_utils
    direnv
    zsh
    gum
    vim
    zmx-binary
    # networking
    xh
    curl
    wget
    doggo
    inetutils
    ethtool
    mosh
    # nix_tools
    nixd
    nil
    nixfmt
    inputs.agenix.packages.x86_64-linux.default
    # security
    openssl
    gpgme
    gnupg
    # dev_langs
    nodejs_22
    unstable.bun
    python3
    go
    gopls
    gotools
    go-tools
    gcc
    jre
    # misc
    fastfetch
    git
  ];

  age.identityPaths = [
    "/home/kierank/.ssh/id_rsa"
    "/etc/ssh/id_rsa"
  ];
  age.secrets = {
    # P-256 key behind the spindle's did:web document.
    spindle-key.file = ../../secrets/spindle-key.age;
    wakatime = {
      file = ../../secrets/wakatime.age;
      path = "/home/kierank/.wakatime.cfg";
      owner = "kierank";
    };
    protonvpn-wg = {
      file = ../../secrets/protonvpn-wg.age;
    };
    garage-env = {
      file = ../../secrets/garage-env.age;
      owner = "garage";
      group = "garage";
    };
    atticd-env = {
      file = ../../secrets/atticd-env.age;
    };
    # Console recovery only. SSH is key-only and sudo needs no password, so this
    # exists purely so a broken boot is something you can log into instead of
    # stare at. Kept in agenix rather than as a hash in a public repo.
    root-password = {
      file = ../../secrets/root-password.age;
    };
    "restic/env".file = ../../secrets/restic/env.age;
    "restic/repo".file = ../../secrets/restic/repo.age;
    "restic/password".file = ../../secrets/restic/password.age;
    smb-kierank = {
      file = ../../secrets/smb-kierank.age;
    };
    crushling = {
      file = ../../secrets/crushling.age;
      owner = "crushling";
    };
    photoprism = {
      file = ../../secrets/photoprism.age;
      owner = "photoprism";
    };
  };

  # `hashedPasswordFile` is a no-op while users.mutableUsers is true: NixOS only
  # applies it when the account is created and defers to local changes after.
  # Setting mutableUsers = false would fix that declaratively but would also
  # lock the console for kierank, who has no hashedPassword at all. So sync it
  # here instead — idempotent, runs after agenix has decrypted, and keeps the
  # committed secret as the single source of truth.
  system.activationScripts.rootPasswordFromAgenix = {
    deps = [
      "agenixInstall"
      "users"
    ];
    text = ''
      if [ -r "${config.age.secrets.root-password.path}" ]; then
        ${pkgs.shadow}/bin/usermod -p "$(cat ${config.age.secrets.root-password.path})" root
      fi
    '';
  };

  programs.nh = {
    enable = true;
    clean.enable = true;
    # Daily: every deploy builds on-host, and a week of leftovers filled terebithia.
    clean.dates = "daily";
    clean.extraArgs = "--keep-since 4d --keep 3";
    flake = "/home/kierank/dots";
  };

  environment.sessionVariables = {
    XDG_CACHE_HOME = "$HOME/.cache";
    XDG_CONFIG_HOME = "$HOME/.config";
    XDG_DATA_HOME = "$HOME/.local/share";
    XDG_STATE_HOME = "$HOME/.local/state";
  };

  atelier = {
    authentication.enable = true;
    machine = {
      enable = true;
      tailscaleHost = "prattle";
    };
  };

  networking = {
    hostName = "prattle";
    # Only here because ZFS demands it, and ZFS is only here for the migration
    # escape hatch below. Both come out together once bcachefs has proven itself.
    hostId = "4e4de3a2";
    useDHCP = true;
    networkmanager.enable = false;
  };

  programs.zsh.enable = true;
  programs.direnv.enable = true;

  users.groups.garage = { };
  users.users.garage = {
    isSystemUser = true;
    group = "garage";
    home = "/var/lib/garage";
    createHome = false;
  };

  users.users = {
    kierank = {
      initialPassword = "changeme";
      isNormalUser = true;
      shell = pkgs.zsh;
      openssh.authorizedKeys.keys = [
        "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCzEEjvbL/ttqmYoDjxYQmDIq36BabROJoXgQKeh9liBxApwp+2PmgxROzTg42UrRc9pyrkq5kVfxG5hvkqCinhL1fMiowCSEs2L2/Cwi40g5ZU+QwdcwI8a4969kkI46PyB19RHkxg54OUORiIiso/WHGmqQsP+5wbV0+4riSnxwn/JXN4pmnE//stnyAyoiEZkPvBtwJjKb3Ni9n3eNLNs6gnaXrCtaygEZdebikr9kS2g9mM696HvIFgM6cdR/wZ7DcLbG3IdTXuHN7PC3xxL+Y4ek5iMreQIPmuvs4qslbthPGYoYbYLUQiRa9XO5s/ksIj5Z14f7anHE6cuTQVpvNWdGDOigyIVS5qU+4ZF7j+rifzOXVL48gmcAvw/uV68m5Wl/p0qsC/d8vI3GYwEsWG/EzpAlc07l8BU2LxWgN+d7uwBFaJV9VtmUDs5dcslsh8IbzmtC9gq3OLGjklxTfIl6qPiL8U33oc/UwqzvZUrI2BlbagvIZYy6rP+q0= kierank@mockingjay"
      ];
      extraGroups = [
        "wheel"
        "media"
        "cdrom"
        "docker" # drive the daemon over DOCKER_HOST=ssh (kloe's kata sandbox)
      ];
    };
    root.openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCzEEjvbL/ttqmYoDjxYQmDIq36BabROJoXgQKeh9liBxApwp+2PmgxROzTg42UrRc9pyrkq5kVfxG5hvkqCinhL1fMiowCSEs2L2/Cwi40g5ZU+QwdcwI8a4969kkI46PyB19RHkxg54OUORiIiso/WHGmqQsP+5wbV0+4riSnxwn/JXN4pmnE//stnyAyoiEZkPvBtwJjKb3Ni9n3eNLNs6gnaXrCtaygEZdebikr9kS2g9mM696HvIFgM6cdR/wZ7DcLbG3IdTXuHN7PC3xxL+Y4ek5iMreQIPmuvs4qslbthPGYoYbYLUQiRa9XO5s/ksIj5Z14f7anHE6cuTQVpvNWdGDOigyIVS5qU+4ZF7j+rifzOXVL48gmcAvw/uV68m5Wl/p0qsC/d8vI3GYwEsWG/EzpAlc07l8BU2LxWgN+d7uwBFaJV9VtmUDs5dcslsh8IbzmtC9gq3OLGjklxTfIl6qPiL8U33oc/UwqzvZUrI2BlbagvIZYy6rP+q0= kierank@mockingjay"
    ];
  };

  # ── Pinned ids ───────────────────────────────────────────────────────
  # These own files on /storage and were allocated dynamically, which means any
  # unrelated new service can shove them sideways. Adding dnsmasq for the
  # gp-gateway took 998 and pushed garage and kloe down one apiece, which would
  # have handed /storage/s3 to the wrong user on the next restore. The static
  # ids in nixpkgs (jellyfin 146, sonarr 274, radarr 275, …) never moved; only
  # these did. Pinned to what the pool was actually written with.
  users.users.garage.uid = 998;
  users.groups.garage.gid = 997;
  users.users.kloe.uid = 997;
  users.groups.kloe.gid = 996;
  # arm's module is off (no optical drive) so it no longer declares this user,
  # but /storage/arm is owned by 990 and something else would eventually be
  # handed that id. Declaring it here keeps the tree resolving to a real account
  # and means re-enabling ARM later does not renumber anything.
  users.groups.arm.gid = 990;
  users.users.arm = {
    uid = 990;
    group = "arm";
    isSystemUser = true;
  };

  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    # Off because it would open every port in `ports` on every interface, and
    # 2222 belongs on the tailnet only. 22 is already in allowedTCPPorts below.
    openFirewall = false;
    # 2222 exists for people who have an account here but no tailnet identity.
    # Tailscale SSH claims port 22 on the tailnet address and authenticates the
    # calling node, so a plain authorized_keys login there never gets a look in.
    # It claims only 22, so sshd on a second port is reachable by ordinary key
    # auth over the same tailnet, jumped through a box they can already log into.
    # Opened on tailscale0 only, below; the LAN still sees 22 alone.
    ports = [
      22
      2222
    ];
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [
      22
      80 # Media dashboard
      445 # Samba
      8096 # Jellyfin
    ];
    allowedUDPPorts = [
      137
      138 # Samba NetBIOS
      443 # HTTP/3: caddy advertises h3 whether or not this is open
    ];
    logRefusedConnections = false;
    rejectPackets = true;
  };

  services.tailscale = {
    enable = true;
    useRoutingFeatures = "both";
    extraSetFlags = [ "--advertise-exit-node" ];
  };

  # ── Boot ─────────────────────────────────────────────────────────────
  # This machine puts its NVMe behind Intel VMD: the drive lives in synthetic
  # PCI domain 0x10000 behind the VMD endpoint at 0000:bc:05.5, so `nvme` has
  # nothing to bind to until `vmd` has exposed that domain. The facter report
  # now covers both, but they are named here anyway — an initrd that cannot see
  # the root disk is an expensive way to discover the hardware report drifted.
  boot.initrd.availableKernelModules = [
    "vmd"
    "nvme"
  ];

  # A locked root account plus a mount that never appears is an unrecoverable
  # console: sulogin refuses, and there is no way in without rebuilding.
  boot.initrd.systemd.emergencyAccess = true;

  # ── GPU ──────────────────────────────────────────────────────────────
  # Quadro P4000 (GP104, Pascal). nouveau cannot drive NVENC, and NVENC is the
  # entire reason the card is in this box: jellyfin transcodes in hardware, and
  # a Quadro carries no concurrent-session cap the way GeForce does.
  #
  # legacy_580 rather than `production`, and this is not a conservatism thing:
  # 580 is the last branch NVIDIA shipped with Maxwell/Pascal/Volta support, so
  # the current production driver (595) would refuse to bind to this GP104 at
  # all. Quadro Pascal keeps security updates on 580 through October 2028.
  # `open = false` for the same generational reason — the open kernel modules
  # want Turing or newer.
  hardware.nvidia = {
    package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
    open = false;
    modesetting.enable = true;
    nvidiaSettings = false; # headless; nothing to point a control panel at
    powerManagement.enable = false;
  };
  # The idiomatic switch for loading the driver, X or no X.
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.graphics.enable = true;

  # ARM rips inside a container, so the runtime has to hand the GPU through.
  hardware.nvidia-container-toolkit.enable = true;

  # fbcon binds to simpledrm's framebuffer early in boot; when nvidia-drm
  # swaps in the real one, the VT console stays unbound and whatever is on
  # the GT 1030's DVI output freezes at hand-off instead of tracking the
  # console. Re-bind it once the driver is up.
  systemd.services.console-fb-rebind = {
    description = "Re-bind the VT console to the nvidia framebuffer";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for vtcon in /sys/class/vtconsole/vtcon*; do
        if grep -q "frame buffer device" "$vtcon/name" && [ "$(cat "$vtcon/bind")" = 0 ]; then
          echo 1 > "$vtcon/bind"
        fi
      done
    '';
  };

  # Jellyfin keeps hardware acceleration in its own encoding.xml, which nixarr
  # does not manage, so without this it is a checkbox somebody clicked once in a
  # web UI and nothing records why. Patch the specific keys before jellyfin
  # starts. Surgical rather than templating the whole file: every other encoding
  # setting stays whatever jellyfin last wrote.
  #
  # GP104 decode list: vp9 is 8-bit only, no av1, mpeg4 is unreliable.
  # HEVC encoding looks better than H.264 at transcode bitrates. UI changes to these don't survive a restart.
  systemd.services.jellyfin-hwaccel = {
    description = "Point jellyfin at NVENC";
    wantedBy = [ "multi-user.target" ];
    before = [ "jellyfin.service" ];
    after = [ "storage.mount" ];
    requires = [ "storage.mount" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail
      E=/storage/.state/nixarr/jellyfin/config/encoding.xml
      # Jellyfin writes this on first run; nothing to patch before then.
      [ -f "$E" ] || exit 0
      X=${pkgs.xmlstarlet}/bin/xmlstarlet

      "$X" ed -L \
        -u "/EncodingOptions/HardwareAccelerationType"   -v nvenc \
        -u "/EncodingOptions/EnableHardwareEncoding"     -v true \
        -u "/EncodingOptions/EnableEnhancedNvdecDecoder" -v true \
        -u "/EncodingOptions/EnableTonemapping"          -v true \
        -u "/EncodingOptions/AllowHevcEncoding"          -v true \
        -u "/EncodingOptions/EnableDecodingColorDepth10Vp9" -v false \
        "$E"

      "$X" ed -L -d "/EncodingOptions/HardwareDecodingCodecs/string" "$E"
      for c in h264 hevc mpeg2video vc1 vp9; do
        "$X" ed -L -s "/EncodingOptions/HardwareDecodingCodecs" \
          -t elem -n string -v "$c" "$E"
      done

      chown jellyfin:media "$E"
      chmod 600 "$E"
    '';
  };

  # jellyfin's home is /var/empty, so CUDA can't cache tonemap_cuda's JIT (~5 s per transcode).
  systemd.services.jellyfin.environment.CUDA_CACHE_PATH =
    "/storage/.state/nixarr/jellyfin/cache/cuda";

  # ── Storage ──────────────────────────────────────────────────────────
  # All of it is bcachefs now. nixpkgs builds the out-of-tree module against
  # this kernel at build time, so a mismatch fails the rebuild, not the boot;
  # the previous generation stays bootable either way.
  boot.supportedFilesystems.bcachefs = true;
  boot.initrd.supportedFilesystems.bcachefs = true;

  # Migration escape hatch, temporary. The 6T pair still carries the old ZFS
  # pool, cleanly exported, right up until it gets formatted. Keeping the module
  # here means a bad restore is answered with `zpool import storage` rather than
  # with a live USB, and the box can simply keep running the old layout on the
  # new hardware while the problem gets sorted out. Delete this line and the
  # hostId above once the bcachefs pool is populated and verified.
  boot.supportedFilesystems.zfs = true;
  boot.zfs.forceImportRoot = false;

  # Four devices in one tiered filesystem: both SSDs labelled `ssd`, both 6T
  # spinners labelled `hdd`, replicas=2. Created by hand during the migration
  # off ZFS rather than by disko, so nothing in this flake is capable of
  # reformatting it. `nofail` keeps a bad mount from wedging the boot; the
  # services that need it already wait on storage.mount via RequiresMountsFor.
  fileSystems."/storage" = {
    device = "UUID=39cb03fc-f9b6-4b3b-970c-07d330d745d2";
    fsType = "bcachefs";
    options = [ "nofail" ];
  };

  # Writeback tiering: writes land on flash, rebalance drains them to the
  # platters, hot reads get promoted back. That is right for the arr databases
  # and kloe's workspaces, and wrong for bulk media, which would push every
  # downloaded byte through the SSD to be read once. So the two bulk trees are
  # pinned to writearound instead: straight to rust, promoted to flash only when
  # something actually reads them. Photos join them: PhotoPrism reads each
  # original once to thumbnail it and serves the cache on the SSD after that.
  systemd.services.storage-tiering = {
    description = "bcachefs tiering policy for /storage";
    after = [ "storage.mount" ];
    requires = [ "storage.mount" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail

      # Filesystem-wide options live in the superblock, and `set-fs-option`
      # refuses a mounted filesystem ("Device or resource busy"). sysfs is the
      # live path and writes through to the superblock just the same. Asserting
      # them here keeps the whole policy readable in one place rather than
      # discoverable only through show-super.
      #
      # sysfs keys filesystems by first-device name, and /dev/sdX has reshuffled
      # on nearly every boot of this machine, so find ours by device label.
      fs=""
      for d in /sys/fs/bcachefs/*/; do
        for l in "$d"dev-*/label; do
          [ -r "$l" ] || continue
          case "$(cat "$l")" in
            ssd.*|hdd.*) fs="$d"; break 2 ;;
          esac
        done
      done
      [ -n "$fs" ] || { echo "no bcachefs fs with hdd./ssd. labels" >&2; exit 1; }

      echo ssd > "$fs/options/foreground_target"
      echo ssd > "$fs/options/promote_target"
      echo hdd > "$fs/options/background_target"

      # Per-directory overrides. Propagate recursively to existing children and
      # are inherited by new files, so this covers everything written later.
      # (The subcommand is set-file-option; older bcachefs-tools called it
      # setattr.)
      ${pkgs.bcachefs-tools}/bin/bcachefs set-file-option \
        --foreground_target=hdd /storage/media /storage/torrents /storage/photos
    '';
  };

  # ── Backups ──────────────────────────────────────────────────────────
  # The bcachefs mirror survives a disk dying. It does not survive a filesystem
  # bug, a stray rm, or the PSU taking both spindles at once, and every copy of
  # this data now lives in one chassis. What is actually irreplaceable is small:
  # ~800M of arr databases and watch history, and ~460M of kloe workspaces. The
  # 250G of media is not backed up on purpose — the arrs can re-fetch it, and
  # paying to store it offsite would buy nothing a re-download does not.
  atelier.backup = {
    enable = true;

    # sqlite, so the writers stop for the length of the snapshot. It runs
    # between 02:00 and 04:00 and moves well under a gigabyte, so the outage is
    # seconds. Consistency is worth more here than an uninterrupted 3am stream.
    services.nixarr = {
      enable = true;
      paths = [ "/storage/.state/nixarr" ];
      exclude = [
        "*-wal"
        "*-shm"
        "*.log"
        "*/transcodes/*"
        "*/cache/*"
        "*/log/*"
      ];
      preBackup = "systemctl stop sonarr radarr prowlarr bazarr seerr jellyfin";
      postBackup = "systemctl start sonarr radarr prowlarr bazarr seerr jellyfin";
    };

    # Files at rest between conversations; kloe reaps these itself, so whatever
    # is here is live work. No writers to quiesce.
    services.kloe = {
      enable = true;
      paths = [ "/storage/kloe/workspaces" ];
    };
  };

  services.bcachefs.autoScrub = {
    enable = true;
    interval = "weekly";
  };

  services.smartd = {
    enable = true;
    autodetect = true;
    notifications.wall.enable = true;
  };

  # ── Nixarr ───────────────────────────────────────────────────────────
  nixarr = {
    enable = true;
    mediaDir = "/storage/media";
    stateDir = "/storage/.state/nixarr";

    vpn = {
      enable = true;
      wgConf = config.age.secrets.protonvpn-wg.path;
    };

    jellyfin = {
      enable = true;
      api.enable = false;
    };

    seerr.enable = true;

    sonarr = {
      enable = true;
      settings-sync.transmission.enable = true;
    };

    radarr = {
      enable = true;
      settings-sync.transmission.enable = true;
    };

    prowlarr = {
      enable = true;
      settings-sync = {
        enable-nixarr-apps = true;
        sonarr.enable = true;
        radarr.enable = true;
      };
    };

    bazarr = {
      enable = true;
      settings-sync = {
        sonarr.enable = true;
        radarr.enable = true;
      };
    };

    transmission = {
      enable = true;
      vpn.enable = true;
      peerPort = 51413;
      extraAllowedIps = [
        "192.168.15.0/24"
        "100.64.0.0/10"
      ];
      extraSettings = {
        download-dir = "/storage/torrents";
        incomplete-dir = "/storage/torrents/.incomplete";
        incomplete-dir-enabled = true;
        rpc-host-whitelist-enabled = false;
        dht-enabled = false;
        lpd-enabled = false;
        peer-limit-global = 1000;
        # Stalled archive torrents would otherwise hold the queue slots ahead of new grabs
        download-queue-enabled = false;
      };
    };
  };

  # ── Tangled spindle (CI) ──────────────────────────────────────────
  # Runs the spindle workflow server here (bare-metal x86_64 with KVM), so CI
  # can use real microVMs. The knot stays on terebithia.
  atelier.services.tangled = {
    enable = true;
    owner = "did:plc:krxbvxvis5skq7jj6eot23ul";
    knot.enable = false;
    spindle = {
      enable = true;
      hostname = "spindle.dunkirk.sh";
      keyFile = config.age.secrets.spindle-key.path;
      # Bind all interfaces so terebithia (the public front) can reach it over
      # Tailscale; the port is restricted to tailscale0 in the firewall below,
      # so it isn't exposed on the LAN.
      bindAddr = "0.0.0.0";
      # 8 logical CPUs / 31 GiB here, shared with the media stack. Budgets two
      # ways per job: 4 GiB + 2 vCPU per microVM, 6 GiB per nixery workflow. At
      # 2 jobs that is 20 GiB worst case, which fits alongside the arrs. It was
      # 4, which could ask for 40 and livelocked the box.
      maxJobCount = 2;
    };
  };

  # 26.11's cargo hook links -sys crates against system libraries, which leaves
  # hydrant's staticlib needing aws-lc at spindle's link step. Drop once
  # tangled's fix-hydrant-aws-lc lands.
  services.tangled.spindle.package = tangledPkgs.spindle.override {
    hydrant-ffi = tangledPkgs.hydrant-ffi.overrideAttrs { dontCargoUseSystemLibs = true; };
  };

  # No per-interface allowlist for tailscale0: tailscaled inserts `-A INPUT -j
  # ts-input` ahead of nixos-fw, and ts-input ends in `-i tailscale0 -j ACCEPT`,
  # so every port is already reachable from the tailnet whatever this says. The
  # list that used to live here named 6555, 8091, 3012, 3013 and 2222 and
  # enforced none of them. Tailnet access is governed by Tailscale ACLs; the
  # global allowedTCPPorts above is what actually gates the LAN.

  # emojibot's background removal; terebithia calls http://prattle:7480/remove.
  atelier.services.bgremove.enable = true;

  # Photos live on the pool because that is where the space is, and the index
  # and thumbnail cache stay on the root SSD where sqlite and random reads are
  # cheap. terebithia holds the public name and the certificate. Drop
  # files into /storage/photos/import over samba and PhotoPrism files them.
  atelier.services.photoprism = {
    enable = true;
    domain = "photos.dunkirk.sh";
    healthUrl = "https://photos.dunkirk.sh/api/v1/status";
    serveVhost = false;
    # Every interface, but 2342 is not in allowedTCPPorts, so only the tailnet
    # reaches it. Binding the tailnet address would race tailscaled at boot.
    listenAddress = "0.0.0.0";
    originalsPath = "/storage/photos/originals";
    importPath = "/storage/photos/import";
    adminUser = "kierank";
    passwordFile = config.age.secrets.photoprism.path;
    # Clear of the dynamic range that already renumbered garage and kloe once.
    uid = 970;
    # samba writes into /storage as group media.
    extraGroups = [ "media" ];
    # The P4000 jellyfin already uses; Quadros have no session cap to share.
    nvidiaGpu = true;
    trustedProxies = [
      "127.0.0.1/32"
      "100.64.0.0/10"
    ];
  };

  # microVM host prerequisite: the vsock transport for the spindle's in-guest
  # agent. softdog backs systemd.watchdog, see hang recovery below.
  boot.kernelModules = [
    "vhost_vsock"
    "softdog"
  ];

  # ── gVisor (runsc): sandbox runtime for kloe's shell tool ─────────────
  # kloe runs its per-conversation sandbox in a docker container here over
  # Tailscale with `--runtime runsc`, so untrusted commands execute in gVisor's
  # userspace kernel instead of sharing the host kernel. Plain path-based OCI
  # runtime. (Kata was tried for full-VM isolation but its runtime-rs wedges the
  # daemon on docker's resource/interactive flags on this stack, so gVisor it is.)
  virtualisation.docker.daemon.settings.runtimes.runsc.path = "${pkgs.gvisor}/bin/runsc";
  # Docker 29.5+ adds a private `time` namespace to containers by default; some
  # sandbox runtimes don't implement it. Harmless to disable (containers just
  # share the host clock) and keeps such a runtime from choking on it.
  virtualisation.docker.daemon.settings.features.time-namespaces = false;

  # Docker's storage stays on the root SSD (the default /var/lib/docker). It was
  # briefly moved to the pool to keep kloe's sleeping sandboxes off the small
  # disk, which measured wrong twice over: root is 18G of 204G used, and the
  # pool is a 7200rpm mirror, so the move spent sandbox I/O latency to buy space
  # nobody needed. A per-chat writable layer is small; the shared image is the
  # only big thing and there is one of it.
  #
  # kloe's WORKSPACES do live on the pool (sandbox.workspaceRoot, declared
  # below): those want durability and snapshots, not iops.
  #
  # Bind mounts come off /storage, so the daemon must not start before the pool
  # is mounted — it would write into a directory the mount then hides.
  systemd.services.docker.unitConfig.RequiresMountsFor = "/storage";

  # The weekly `docker system prune -f` (enabled with ARM) removes every STOPPED
  # container, which is precisely how kloe now parks an idle conversation's
  # sandbox. Left alone it would quietly undo the warm tier once a week and hand
  # people back an empty environment. kloe ages its own containers out (a 30-day
  # TTL renewed by use, and a cap on how many sleep at once), so the prune only
  # has to leave them alone.
  virtualisation.docker.autoPrune.flags = [
    "--filter"
    "label!=kloe-sandbox=1"
  ];

  # The identity kloe (on terebithia) lands as. It exists here only to hold a
  # login and the docker group; the tailnet ACL is what decides who may become
  # it, and docker's `dial-stdio` needs a shell to be spawned from.
  users.groups.kloe = { };
  users.users.kloe = {
    isSystemUser = true;
    group = "kloe";
    extraGroups = [ "docker" ];
    home = "/var/lib/kloe";
    createHome = true;
    shell = pkgs.bash;
    # kloe gets a rapid burst of short SSH sessions (terebithia's sandbox doing
    # `docker dial-stdio`), each spinning user@997.service up and down. A deploy
    # that lands mid-teardown finds /run/user/997 half-gone and per-user
    # activation dies with EACCES, failing the whole switch. Linger pins the
    # user manager up so there's no teardown window to race.
    linger = true;
  };

  # ── crushling: a Crush agent per Slack thread ─────────────────────
  # Here rather than on terebithia because it talks to each sandbox over a
  # unix socket in a bind mount. Sandboxes run as uid 979, the bridge's own.
  atelier.services.crushling = {
    enable = true;
    domain = "crushling.dunkirk.sh";
    repository = "https://github.com/taciturnaxolotl/crushling";
    secretsFile = config.age.secrets.crushling.path;
    uid = 979;
    # terebithia has the public name and proxies Slack's events here over
    # the tailnet.
    events.address = "100.105.247.54";
    healthUrl = "https://crushling.dunkirk.sh/health";
  };
  # A changed secret only takes effect when the bridge restarts.
  systemd.services.crushling.restartTriggers = [ config.age.secrets.crushling.file ];

  # ── ARM (Automatic Ripping Machine) ───────────────────────────────
  # Off until this chassis has an optical drive. The 5820 arrived without one,
  # so /dev/sr0 does not exist, and docker refuses to start a container with a
  # --device that is not there — which is why this unit has been failing on
  # every boot since the move. Flip it back on once the 5.25" ODD bay is
  # populated; nvidiaGpu below is already right for the P4000.
  atelier.services.arm = {
    enable = false;
    nvidiaGpu = true;
    tmdbApiKey = "d02571bf8c4e4d232a05dc9a764992db";
    makemkvKey = "T-BSaJ6gwgMx4eIggWkVYXiVP_6zehm7WAO9dEydvzOHFHoZ6YQ82BL5cGpYDxvyRWnS";
  };

  # GlobalProtect → Tailscale subnet router. The gateway is a full tunnel
  # (pushes 0.0.0.0/0), so we ignore its routes and advertise only these campus
  # ranges: 10.40/16 covers internal services like 10.40.10.48, 163.11/16 is
  # Cedarville's public range plus the internal DNS servers (163.11.75.113/119).
  atelier.services.gpGateway = {
    enable = true;
    routes = [
      "10.40.0.0/16"
      "163.11.0.0/16"
    ];
  };

  # Root folders and hardlinks for Sonarr/Radarr
  services.sonarr.settings.mediaManagement = {
    useHardlinksInsteadOfCopy = true;
    recycleBin = "/storage/.trash";
    recycleBinCleanupDays = 7;
  };
  services.radarr.settings.mediaManagement = {
    useHardlinksInsteadOfCopy = true;
    recycleBin = "/storage/.trash";
    recycleBinCleanupDays = 7;
  };

  services.prowlarr.settings.auth.required = "DisabledForLocalAddresses";
  services.sonarr.settings.auth.required = "DisabledForLocalAddresses";
  services.radarr.settings.auth.required = "DisabledForLocalAddresses";

  # nixarr's settings-sync runs as a oneshot wanted by prowlarr.service, so it
  # fires while prowlarr is still coming up from the same activation. On
  # 2026-09-11 it caught prowlarr mid-migration, got "database is locked" out of
  # sqlite, and exited non-zero. switch-to-configuration reports a failed unit,
  # the deploy reads that as a failed activation, and the whole generation rolls
  # back -- which is how a tag sync for an indexer took botme, cap, jellyfin and
  # docker down with it.
  #
  # Retrying covers the lock, which clears in seconds. The second half matters
  # more than the first: if every retry fails the unit ends up failed on its own
  # after activation has moved on, so the machine keeps the generation. A
  # convenience sync for indexer settings should not be able to roll back the
  # host, and Restart= is what buys that, not just the retries.
  systemd.services.prowlarr-sync-config = {
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "15s";
    };
    unitConfig = {
      StartLimitIntervalSec = "10m";
      StartLimitBurst = 10;
    };
  };

  # Media/torrent directory structure (hardlinks require same filesystem)
  systemd.tmpfiles.rules = [
    # spindle microVM image (spindle resolves <name>/spec.json under imageDir)
    "d /var/lib/spindle/images 0755 root root -"
    "L+ /var/lib/spindle/images/nixos - - - - ${tangledPkgs.spindle-nixos-image}"
    "d /storage/media/movies 2775 root media -"
    "d /storage/media/tv 2775 root media -"
    "d /storage/torrents 2775 root media -"
    "d /storage/torrents/.incomplete 2775 root media -"
    "d /storage/.trash 2775 root media -"
    "d /storage/s3 0750 garage garage -"
    "d /storage/s3/meta 0750 garage garage -"
    "d /storage/s3/data 0750 garage garage -"
    # The durable half of kloe's sandboxes: one directory per conversation,
    # bind-mounted at /workspace (sandbox.workspaceRoot, set on terebithia).
    # kloe creates each chat's directory and reaps it when the chat's sandbox is
    # gone; this is only the root they live under.
    "d /storage/kloe 0755 root root -"
    "d /storage/kloe/workspaces 0711 root root -"
    "d /storage/kierank 2770 kierank media -"
  ];

  # ── Recyclarr (TRaSH Guides sync) ─────────────────────────────────────
  services.recyclarr = {
    enable = true;
    configuration = {
      radarr.movies = {
        base_url = "http://localhost:7878";
        api_key._secret = "/storage/.state/nixarr/secrets/radarr.api-key";
        delete_old_custom_formats = true;
        quality_definition.type = "movie";
        quality_profiles = [
          { trash_id = "d1d67249d3890e49bc12e275d989a7e9"; } # HD Bluray + WEB
        ];
      };
      sonarr.tv = {
        base_url = "http://localhost:8989";
        api_key._secret = "/storage/.state/nixarr/secrets/sonarr.api-key";
        delete_old_custom_formats = true;
        quality_definition.type = "series";
        quality_profiles = [
          { trash_id = "72dae194fc92bf828f32cde7744e51a1"; } # WEB-1080p
        ];
      };
    };
  };

  # Fix Transmission umask so Radarr/Sonarr can read downloaded files
  systemd.services.transmission.serviceConfig.UMask = lib.mkForce "0002";

  # Archive torrents hold ~1000 files each; the default soft limit of 1024 stops them with EMFILE
  systemd.services.transmission.serviceConfig.LimitNOFILE = 65536;

  # Fix Transmission RPC host whitelist — nixarr doesn't set rpc-host-whitelist-enabled,
  # so Transmission defaults it to true with an empty host list, blocking Tailscale Serve.
  # Append a second ExecStartPre that patches settings.json after nixarr's prestart creates it.
  systemd.services.transmission.serviceConfig.ExecStartPre = [
    "+${pkgs.writeShellScript "transmission-fix-whitelist" ''
      SETTINGS="/storage/.state/nixarr/transmission/.config/transmission-daemon/settings.json"
      if [ -f "$SETTINGS" ]; then
        ${pkgs.jq}/bin/jq '."rpc-host-whitelist-enabled" = false' "$SETTINGS" > "$SETTINGS.tmp"
        mv "$SETTINGS.tmp" "$SETTINGS"
        chown transmission:media "$SETTINGS"
        chmod 600 "$SETTINGS"
      fi
    ''}"
  ];

  # ── ProtonVPN NAT-PMP port forwarding ─────────────────────────────────
  # Requests a public port from ProtonVPN's gateway every 45s via NAT-PMP
  # and pushes it to Transmission inside the VPN namespace.
  systemd.services.protonvpn-port-forward = {
    description = "NAT-PMP port forwarding through ProtonVPN for Transmission";
    bindsTo = [
      "wg.service"
      "transmission.service"
    ];
    after = [
      "wg.service"
      "transmission.service"
    ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      Restart = "on-failure";
      User = "transmission";
      Group = "media";

      # JoinsNamespaceOf only shares namespaces systemd itself created, and
      # nixarr points transmission at a netns that wg.service made out of band.
      # So this unit was silently running on the host network and every NAT-PMP
      # request went nowhere. Enter the namespace the same way transmission does.
      NetworkNamespacePath = "/run/netns/wg";

      # Inside that netns, 10.0.0.0/8 routes back to the host over veth-wg so the
      # arrs stay reachable, and ProtonVPN's NAT-PMP gateway (10.2.0.1) falls
      # inside that range. A /32 wins on longest-prefix match and puts the
      # gateway back on wg0. Runs as root ("+"), still inside the netns.
      #
      # The forwarded port changes on reconnect, so the loop keeps it open in its
      # own chain; nixarr's rules only ever allow the static peerPort.
      ExecStartPre = "+${pkgs.writeShellScript "protonvpn-pf-setup" ''
        ${pkgs.iproute2}/bin/ip route replace 10.2.0.1/32 dev wg0
        ${pkgs.iptables}/bin/iptables -N proton-pf 2>/dev/null || ${pkgs.iptables}/bin/iptables -F proton-pf
        ${pkgs.iptables}/bin/iptables -C INPUT -i wg0 -j proton-pf 2>/dev/null \
          || ${pkgs.iptables}/bin/iptables -A INPUT -i wg0 -j proton-pf
      ''}";
      AmbientCapabilities = [
        "CAP_NET_ADMIN"
        "CAP_NET_RAW"
      ];

      ExecStart = pkgs.writeShellScript "protonvpn-port-forward" ''
        sleep 5
        GATEWAY=10.2.0.1
        # Transmission's RPC binds to the netns address, not localhost
        RPC=http://192.168.15.1:9091/transmission/rpc
        CURRENT=

        apply_port() {
          for proto in tcp udp; do
            ${pkgs.iptables}/bin/iptables -A proton-pf -p "$proto" --dport "$1" -j ACCEPT || return 1
          done
          SID=$(${pkgs.curl}/bin/curl -s -m 10 -D - -o /dev/null "$RPC" \
            | ${pkgs.gnused}/bin/sed -n 's/^X-Transmission-Session-Id: *\([^[:space:]]*\).*/\1/Ip')
          ${pkgs.curl}/bin/curl -sf -m 10 "$RPC" \
            -H "X-Transmission-Session-Id: $SID" \
            --data "{\"method\":\"session-set\",\"arguments\":{\"peer-port\":$1}}" \
            | ${pkgs.gnugrep}/bin/grep -q '"result":"success"'
        }

        echo "starting NAT-PMP loop, gateway=$GATEWAY"
        while true; do
          TCP_OUT=$(${pkgs.libnatpmp}/bin/natpmpc -a 1 0 tcp 60 -g "$GATEWAY" 2>&1) || true
          ${pkgs.libnatpmp}/bin/natpmpc -a 1 0 udp 60 -g "$GATEWAY" >/dev/null 2>&1 || true
          PORT=$(echo "$TCP_OUT" | ${pkgs.gawk}/bin/awk '/Mapped public port/ {print $4}')
          if ! [ "$PORT" -gt 0 ] 2>/dev/null; then
            echo "no port mapped: $(echo "$TCP_OUT" | tail -1)"
          elif [ "$PORT" != "$CURRENT" ]; then
            ${pkgs.iptables}/bin/iptables -F proton-pf
            if apply_port "$PORT"; then
              CURRENT=$PORT
              echo "transmission now listening on forwarded port $PORT"
            else
              CURRENT=
              echo "mapped port $PORT but could not apply it, retrying"
            fi
          fi
          sleep 45
        done
      '';
    };
  };

  # ── ProtonVPN tunnel watchdog ─────────────────────────────────────────
  # Something upstream occasionally blackholes a single WireGuard UDP flow while
  # Proton itself stays reachable. Moving to a new source port recovers it.
  systemd.services.protonvpn-watchdog = {
    description = "Move WireGuard to a new source port when the ProtonVPN tunnel goes quiet";
    bindsTo = [ "wg.service" ];
    after = [ "wg.service" ];
    wantedBy = [
      "multi-user.target"
      "wg.service"
    ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
      NetworkNamespacePath = "/run/netns/wg";
      CapabilityBoundingSet = [
        "CAP_NET_ADMIN"
        "CAP_NET_RAW"
      ];
      ExecStart = pkgs.writeShellScript "protonvpn-watchdog" ''
        fails=0
        while ${pkgs.coreutils}/bin/sleep 20; do
          if ${pkgs.iputils}/bin/ping -q -I wg0 -c 3 -W 3 10.2.0.1 >/dev/null 2>&1; then
            [ "$fails" -ge 3 ] && echo "tunnel is back after $fails failed checks"
            fails=0
            continue
          fi
          fails=$((fails + 1))
          # each failed check takes ~30s, so this is roughly every 3 minutes
          if [ $((fails % 6)) -eq 0 ]; then
            port=$((RANDOM % 20000 + 40000))
            echo "tunnel quiet for $fails checks, moving to source port $port"
            ${pkgs.wireguard-tools}/bin/wg set wg0 listen-port "$port"
          fi
        done
      '';
    };
  };

  # ── Media dashboard + reverse proxy ───────────────────────────────────
  services.caddy = {
    enable = true;
    virtualHosts.":80" = {
      extraConfig = ''
        root * ${./media-dashboard}
        file_server

        handle /jellyfin/* {
          reverse_proxy localhost:8096
        }
        handle /seerr/* {
          reverse_proxy localhost:5055
        }
        handle /sonarr/* {
          reverse_proxy localhost:8989
        }
        handle /radarr/* {
          reverse_proxy localhost:7878
        }
        handle /prowlarr/* {
          reverse_proxy localhost:9696
        }
        handle /bazarr/* {
          reverse_proxy localhost:6767
        }
        handle /transmission/* {
          reverse_proxy localhost:9091
        }
        handle /garage/* {
          reverse_proxy localhost:3902
        }

        # Garage's admin API is loopback-only, and its S3 API rejects anything
        # unsigned (403), so neither is a health check. Expose just the admin
        # /health here; terebithia puts it on s3.dunkirk.sh/_health for the
        # status worker, which only speaks public HTTPS.
        handle /_health {
          rewrite * /health
          reverse_proxy localhost:3903
        }
      '';
    };
  };

  # ── FlareSolverr (Cloudflare bypass for Prowlarr indexers) ───────────
  services.flaresolverr = {
    enable = true;
    port = 8191;
  };

  # ── Samba ─────────────────────────────────────────────────────────────
  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "workgroup" = "WORKGROUP";
        "server string" = "prattle";
        "server role" = "standalone server";
        "map to guest" = "Bad User";
        "hosts allow" = "192.168.0.0/16 100.64.0.0/10 127.0.0.1";
        "hosts deny" = "0.0.0.0/0";
      };
      storage = {
        path = "/storage";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = "kierank";
        "create mask" = "0664";
        "directory mask" = "0775";
        "force group" = "media";
      };
      media = {
        path = "/storage/media";
        browseable = "yes";
        "read only" = "yes";
        "guest ok" = "yes";
        "force group" = "media";
      };
    };
  };

  services.samba-wsdd = {
    enable = true;
    openFirewall = true;
  };

  # Set kierank's Samba password from the agenix secret on every rebuild.
  systemd.services.samba-kierank-passwd = {
    wantedBy = [ "multi-user.target" ];
    after = [ "samba-smbd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      pw=$(cat ${config.age.secrets.smb-kierank.path})
      printf '%s\n%s\n' "$pw" "$pw" | ${pkgs.samba}/bin/smbpasswd -a -s kierank
    '';
  };

  # ── Garage (S3-compatible object store) ─────────────────────────────
  services.garage = {
    enable = true;
    package = pkgs.garage_2;
    settings = {
      metadata_dir = "/storage/s3/meta";
      data_dir = "/storage/s3/data";
      db_engine = "lmdb";
      replication_factor = 1;
      consistency_mode = "consistent";
      rpc_bind_addr = "[::]:3901";
      rpc_public_addr = "127.0.0.1:3901";
      s3_api = {
        s3_region = "garage";
        api_bind_addr = "[::]:3900";
        root_domain = ".s3.garage.localhost";
      };
      s3_web = {
        bind_addr = "[::]:3902";
        root_domain = ".web.garage.localhost";
      };
      admin = {
        api_bind_addr = "127.0.0.1:3903";
      };
    };
  };

  # Custom paths need a static user; disable DynamicUser so tmpfiles ownership works
  systemd.services.garage = {
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "garage";
      Group = "garage";
      ExecStartPre = "!${pkgs.bash}/bin/bash -c 'mkdir -p /storage/s3/meta /storage/s3/data && chown garage:garage /storage/s3 && chown -R garage:garage /storage/s3/meta /storage/s3/data'";
    };
    after = [ "storage.mount" ];
    requires = [ "storage.mount" ];
  };

  services.garage.environmentFile = config.age.secrets.garage-env.path;

  # Bootstrap garage: generate RPC secret, assign layout, create default key/bucket
  systemd.services.garage-bootstrap = {
    description = "Bootstrap Garage cluster (one-time setup)";
    after = [ "garage.service" ];
    requires = [ "garage.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      EnvironmentFile = config.services.garage.environmentFile or null;
    };
    path = [
      config.services.garage.package
      pkgs.coreutils
    ];
    script = ''
      set -euo pipefail
      GARAGE="${config.services.garage.package}/bin/garage"

      # Wait for garage to be ready
      for i in $(seq 1 30); do
        if $GARAGE status 2>/dev/null; then break; fi
        sleep 1
      done

      # `node id` prints id@addr; `layout assign` only matches the bare id.
      NODE_ID=$($GARAGE node id 2>/dev/null | head -1 | cut -d@ -f1)
      echo "Node ID: $NODE_ID"

      # Gate on the layout itself, not a marker file: a marker cannot tell
      # "applied" from "tried and failed". The old `|| true` here plus an
      # unconditional touch meant one bad first run left the node with no role
      # and no way to retry, so garage served nothing and answered 503 from the
      # admin API while systemd still reported it as running.
      LAYOUT=$($GARAGE layout show)
      case "$LAYOUT" in
        *"No nodes currently have a role"*)
          VERSION=$(( $(echo "$LAYOUT" | sed -n 's/^Current cluster layout version: //p') + 1 ))
          $GARAGE layout assign -z dc1 -c 1G "$NODE_ID"
          $GARAGE layout apply --version "$VERSION"
          ;;
      esac

      # Bucket and key creation stay tolerant on purpose: "already exists" is
      # the expected failure on every boot after the first.
      $GARAGE bucket create default || true
      $GARAGE key create default || true
      $GARAGE bucket allow --read --write --owner default --key default || true

      echo "Garage bootstrap complete"
    '';
  };

  # ── Attic (Nix binary cache) ──────────────────────────────────────────
  # Tailnet-only cache so CI and both servers reuse custom-built packages
  # (knot, herald, the tangled bits) instead of recompiling them every deploy.
  # SQLite + local storage under /var/lib/atticd on the SSD root; the tailnet
  # provides transport encryption, so it binds plain HTTP and 8091 is opened
  # only on tailscale0 (same pattern as spindle). The RS256 signing secret
  # lives in the agenix env file.
  services.atticd = {
    enable = true;
    environmentFile = config.age.secrets.atticd-env.path;
    settings.listen = "[::]:8091";
  };

  atelier.stoker.coordinator = true;

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };

  # ── OOM and hang recovery ────────────────────────────────────────────
  # The box livelocked under memory pressure and stayed down until someone
  # hit the power button. Three layers, each catching what the last misses.

  # Kills the worst cgroup on sustained pressure. Enabled by default, but
  # the slices that opt into it are not.
  systemd.oomd = {
    enableRootSlice = true;
    enableSystemSlice = true;
    enableUserSlices = true;
  };

  # Reboot on a stuck kernel rather than halt forever, which is the default.
  # page-cluster 0 drops swap readahead, wasted work against zram.
  boot.kernel.sysctl = {
    "kernel.panic" = 10;
    "kernel.panic_on_oops" = 1;
    "kernel.hung_task_panic" = 1;
    "kernel.softlockup_panic" = 1;
    "kernel.hardlockup_panic" = 1;
    "vm.page-cluster" = 0;
  };

  # softdog, since BIOS 2.2.0 locks iTCO's NO_REBOOT and has no watchdog token.
  # Catches hung userspace and shutdowns; hard lockups go through hardlockup_panic.
  systemd.settings.Manager = {
    WatchdogDevice = "/dev/watchdog0";
    RuntimeWatchdogSec = "60s";
    RebootWatchdogSec = "10min";
  };

  # avoid little fingers messing with the power button
  services.logind.settings.Login.HandlePowerKey = "ignore";

  # BIOS updates via LVFS capsules (uefi_capsule needs udisks to find the ESP).
  services.fwupd.enable = true;
  services.udisks2.enable = true;

  services.journald.settings.Journal = {
    SystemMaxUse = "100M";
    MaxRetentionSec = "7day";
  };

  system.stateVersion = "23.05";
}
