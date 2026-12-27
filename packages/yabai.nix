{
  fetchFromGitHub,
  yabai,
}:

# Upstream's scripting addition can't find its hooks in the macOS 27 Dock, so
# space commands exit 0 and do nothing. 27.3 also rejects yabai's usual way of
# moving windows between spaces. This branch is upstream master plus fixes for
# both. Dock updates can break it again: run `make dock-check` in the source.
# https://github.com/koekeishiya/yabai/issues/2832
# https://github.com/koekeishiya/yabai/issues/2853
yabai.overrideAttrs (old: {
  version = "7.1.25-goldengate";

  src = fetchFromGitHub {
    owner = "BipinBelbase";
    repo = "yabai";
    rev = "dec25faf86f581bbd0e0be9ee15fe4ae7a7a7b43";
    hash = "sha256-iZB43ihhRMDOx844I+7Fd72RjekqIu52yG38Dgzzygg=";
  };

  # dyld refuses to dlopen a Mach-O without LC_UUID, and nixpkgs strips it for
  # reproducibility, so the addition could never load into the Dock.
  # https://github.com/NixOS/nixpkgs/issues/547323
  postPatch = (old.postPatch or "") + ''
    substituteInPlace makefile --replace-fail " -Wl,-no_uuid" ""
  '';

  # The fork tracks a branch, so the binary still reports the upstream tag.
  doInstallCheck = false;

  meta = old.meta // {
    homepage = "https://github.com/BipinBelbase/yabai";
    platforms = [ "aarch64-darwin" ];
  };
})
