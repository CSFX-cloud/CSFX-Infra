{ lib, stdenv, fetchurl, flex, bison, bc, perl, openssl, elfutils, versions }:

let
  arch = if stdenv.hostPlatform.isAarch64 then "arm64" else "amd64";
  pin = versions.csfxGuestKernel;
in
stdenv.mkDerivation {
  pname = "csfx-guest-kernel";
  inherit (pin) version;

  src = fetchurl { inherit (pin) url sha256; };
  baseConfig = fetchurl pin.baseConfig.${arch};

  nativeBuildInputs = [ flex bison bc perl ];
  buildInputs = [ openssl elfutils ];
  enableParallelBuilding = true;

  postPatch = "patchShebangs scripts";

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild
    bash ${./csfx-guest-kernel/build.sh} . "$baseConfig" ${./csfx-guest-kernel/kubernetes.config} "$out"
    runHook postBuild
  '';

  dontInstall = true;

  meta.platforms = lib.platforms.linux;
}
