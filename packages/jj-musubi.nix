{
  lib,
  stdenv,
  fetchurl,
}:

# Prebuilt release; a source build pulls in all of jj-lib for no gain.
# It links a pinned jj-lib, so bump `jujutsu-musubi` in overlays/default.nix
# to the matching jj release alongside it.
stdenv.mkDerivation rec {
  pname = "jj-musubi";
  version = "0.47.1";

  src = fetchurl {
    url = "https://github.com/bos/jj-musubi/releases/download/v${version}/jj-musubi-${version}-aarch64-apple-darwin.tar.gz";
    hash = "sha256-VHFXgQaIuYJJfpvbP5mJaUrz0sspiVGWTNy29tY/9h4=";
  };

  installPhase = ''
    runHook preInstall
    install -Dm755 musubi $out/bin/musubi
    runHook postInstall
  '';

  meta = {
    description = "Live sync for Jujutsu repositories across machines";
    homepage = "https://www.serpentine.com/software/jj-musubi/";
    license = lib.licenses.asl20;
    mainProgram = "musubi";
    platforms = [ "aarch64-darwin" ];
  };
}
