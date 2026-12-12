# SPDX-License-Identifier: MIT OR Apache-2.0
# cmxr: the released programs of the corbet-libre/cmxr repository (the daemon `cmxrd`, the command line `cmxrctl` and the tray
# `cmxr-tray`), fetched by version and checksum; nothing is compiled here. The release holds one static binary per program and
# platform (SHA256SUMS lists them). To move to a new release, change `version` and every `hash` together: a hash is the release's
# SHA256SUMS line for the asset, as SRI (`nix hash convert --hash-algo sha256 --to sri <hex>`).
{ pkgs }:
let
  inherit (pkgs) lib;
  version = "0.2.0";
  system = pkgs.stdenv.hostPlatform.system;

  # One entry per platform the release was built for. aarch64-linux has no entry: the release does not hold that platform yet.
  releases = {
    x86_64-linux = {
      triple = "x86_64-unknown-linux-musl";
      hashes = {
        cmxrd = "sha256-ZWTaHO9YQe+zVak4skh+GhxtqFNP0YVronKAWpuEAXU=";
        cmxrctl = "sha256-pmft7NYsSw65Ug92CJHmwE1Tv4Fg1hwZO05Xy3KOe+A=";
        cmxr-tray = "sha256-Pe0bP9GJvGzuXd0beHTfbAeFBcf3lqyjWQCtTwqz/HQ=";
      };
    };
  };
  release = releases.${system} or null;

  meta = {
    description = "Semantic PipeWire control plane and StatusNotifier frontend";
    license = [ lib.licenses.lgpl3Only ];
    platforms = lib.platforms.linux;
    mainProgram = "cmxrctl";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };

  asset = program: pkgs.fetchurl {
    url = "https://git.corbet.ch/corbet-libre/cmxr/releases/download/v${version}/${program}-v${version}-${release.triple}";
    hash = release.hashes.${program};
  };
in
if release == null then
  # Evaluates everywhere, so the checks of the other systems stay evaluable; building it says what is missing.
  pkgs.runCommand "cmxr-${version}-unavailable" { inherit meta; } ''
    echo "cmxr ${version} has no release for ${system}; the release holds x86_64-linux only" >&2
    exit 1
  ''
else
  pkgs.stdenvNoCC.mkDerivation {
    pname = "cmxr";
    inherit version meta;

    dontUnpack = true;
    dontBuild = true;
    # the binaries stay byte-identical to the release (static: nothing to patch, already stripped)
    dontFixup = true;

    # These programs deliberately remain unwrapped. On Arch they must talk to the distro's running PipeWire with the distro's
    # pw-dump/wpctl/pw-link/pactl. The service planes provide their PATH; baking a second nixpkgs PipeWire into this package
    # would create the split-brain install the backend module is designed to prevent.
    installPhase = ''
      runHook preInstall
      install -Dm755 ${asset "cmxrd"} $out/bin/cmxrd
      install -Dm755 ${asset "cmxrctl"} $out/bin/cmxrctl
      install -Dm755 ${asset "cmxr-tray"} $out/bin/cmxr-tray
      runHook postInstall
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      [ "$($out/bin/cmxrctl --version)" = "cmxrctl ${version}" ]
      runHook postInstallCheck
    '';
  }
