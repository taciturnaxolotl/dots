{ inputs, lib }:
final: prev:
let
  # A flake input's package for whatever system is being evaluated.
  fromInput = name: inputs.${name}.packages.${prev.stdenv.hostPlatform.system}.default;
in
{
  unstable = import inputs.nixpkgs-unstable {
    system = final.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };

  zmx-binary = prev.callPackage ../packages/zmx.nix { };

  # Not `drift`: nixpkgs already has an unrelated package by that name.
  drift-diff = prev.callPackage ../packages/drift.nix { };

  terminal-wakatime = fromInput "terminal-wakatime";
  wakatime-ls = fromInput "wakatime-ls";
  stoker = fromInput "stoker";

  # spicetify-nix's extension and theme sets, for programs.spicetify.
  spicePkgs = inputs.spicetify-nix.legacyPackages.${prev.stdenv.hostPlatform.system};

  # Source only, for the quality profiles atelier.media offers.
  inherit (inputs) trash-guides;
}
// lib.optionalAttrs prev.stdenv.hostPlatform.isLinux {
  bore-auth = prev.callPackage ../packages/bore-auth.nix { };
  pear = fromInput "pear";
  herald = fromInput "herald";
  potluck = fromInput "potluck";
  lard = fromInput "lard";
  tangle-of-trust = fromInput "tangle-of-trust";

  # Lets the knot run a post-receive hook; see modules/nixos/services/knot-sync.nix.
  # Tangled builds each crate separately (crate2nix), so the patch goes on
  # knot-receive. Passing crateOverrides replaces tangled's own, so they are
  # repeated here from its nix/cargo-nix.nix; recheck them when bumping tangled.
  knot-rs = inputs.tangled.packages.${prev.stdenv.hostPlatform.system}.knot-rs.override {
    crateOverrides =
      prev.defaultCrateOverrides
      // lib.genAttrs [ "bobbin" "knot-migrate" "knot-server" "knotmirror" "shuttle" "tranquil-gate" ] (
        _: _: {
          extraRustcOpts = [
            "-C"
            "lto=fat"
          ];
        }
      )
      // {
        lexicons = _: { TANGLED_LEXICONS_DIR = "${inputs.tangled}/lexicons"; };
        knot-lexicons = _: { TANGLED_LEXICONS_DIR = "${inputs.tangled}/lexicons"; };
        prost-protovalidate-types = _: { nativeBuildInputs = [ prev.buildPackages.protobuf ]; };
        knot-receive = _: { patches = [ ../patches/knot-post-receive-hook.patch ]; };
      };
  };

  # runsc >= 20261116 needs sidecars in bin/gvisor-bin that nixpkgs doesn't build.
  # Drop once NixOS/nixpkgs#596344 is fixed.
  gvisor = prev.gvisor.overrideAttrs (old: {
    hardeningDisable = [ "all" ];
    subPackages = old.subPackages ++ [
      "runsc/cmd/sentry"
      "runsc/cmd/netgofer"
      "runsc/cmd/metricserver"
      "runsc/checkpointgofer"
    ];
    postInstall = ''
      bin=$out/bin/gvisor-bin
      mkdir -p $bin
      mv $out/bin/sentry $bin/gvisor_sentry
      mv $out/bin/netgofer $bin/runsc-netgofer
      mv $out/bin/metricserver $bin/runsc-metric-server
      mv $out/bin/checkpointgofer $bin/checkpointgofer
      # Flags from the upstream BUILD files: freestanding, no libc, no runtime.
      sidecar() {
        $CC -Os -fno-pie -no-pie -ffreestanding -fno-sanitize=all -fno-stack-protector \
          -fno-asynchronous-unwind-tables -fno-unwind-tables -static -nostdlib -nostartfiles \
          -Wl,--build-id=none -Wl,--gc-sections -Wl,-s -Wl,-n \
          -o $bin/$2 runsc/$1/$1.c
      }
      sidecar prewarmer gvisor-sentry-prewarmer
      sidecar procumounter gvisor-proc-umounter
      sidecar fdparking runsc-fd-parking
    ''
    + old.postInstall;
  });

  # nix 2.34 aborts the daemon whenever a substituter is unreachable. A failing
  # narinfo worker sets the thread pool's quit flag, the next worker logs its own
  # error through TunnelLogger, and that write throws Interrupted from inside a
  # catch block, unwinding out of the worker thread. The client just sees "Nix
  # daemon disconnected unexpectedly". NixOS/nix#3768 (open since 2020) and
  # NixOS/nix#12871. Drop this once upstream lands a fix.
  nixVersions = prev.nixVersions.extend (
    _finalNix: prevNix: {
      nixComponents_2_34 = prevNix.nixComponents_2_34.appendPatches [
        ../patches/nix-2.34-daemon-no-interrupt-on-client-write.patch
      ];
    }
  );
}
// lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
  # direnv fish tests are killed (SIGKILL) in the Nix sandbox on Darwin since
  # the libarchive 3.8.4->3.8.6 bump; skip until upstream fixes it.
  # https://github.com/NixOS/nixpkgs/issues/507531
  direnv = prev.direnv.overrideAttrs (_: {
    doCheck = false;
  });

  # Upstream yabai has no macOS 27 support, so space switching silently does
  # nothing there. Built on unstable's yabai, which compiles from source and so
  # can take a different revision. See packages/yabai.nix.
  yabai = prev.callPackage ../packages/yabai.nix {
    inherit (final.unstable) yabai;
  };

  # macOS 27 leaves borders behind in Mission Control and around hidden apps.
  jankyborders = prev.jankyborders.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      # Drop once https://github.com/FelixKratz/JankyBorders/pull/210 is released.
      (final.fetchpatch {
        url = "https://github.com/FelixKratz/JankyBorders/commit/0017b53b9ec8eed21dc33bdbb9d2bbe383574a54.patch";
        includes = [ "src/*" ];
        hash = "sha256-MhzC2gAebHjUGJK7F3IEbo1rDa8M2CzgIXlw0QrowxM=";
      })
      # Ours, on top of that one. Drop once upstream skips hidden apps.
      ../patches/jankyborders-macos27-hidden-apps.patch
    ];
  });

  jj-musubi = prev.callPackage ../packages/jj-musubi.nix { };

  # jj-musubi links jj-lib 0.48.0, so the jj CLI on the same repos has to
  # match. Bump both together; drop this once nixpkgs reaches 0.48.
  jujutsu-musubi = prev.jujutsu.overrideAttrs (
    finalAttrs: _: {
      version = "0.48.0";
      src = prev.fetchFromGitHub {
        owner = "jj-vcs";
        repo = "jj";
        tag = "v${finalAttrs.version}";
        hash = "sha256-87Q+cDsedihfSwLeRjPeAdVTvgU74BmBrgiZ73NjAKs=";
      };
      cargoHash = "sha256-jjxp+fV/UfpZ/m8cJQPA4dH+sB8BQDjJJbjmUIq5w6U=";
      doCheck = false;
    }
  );
}
