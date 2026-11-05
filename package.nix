# SPDX-License-Identifier: MIT OR Apache-2.0
{ pkgs, craneLib, caudioSrc }:
let
  # The reusable Rust mechanism lives in corbet-libs/caudio (flake input, FSL).
  # Only files Cargo consumes belong to the package source. In particular, editing prose or a Nix
  # module must not rebuild the Rust application. Keep all of tests rather than using Crane's
  # default Rust-only filter: the integration harness executes its shell fixtures at runtime.
  # A flake input with `flake = false` is a source attrset (its outPath is a string with context), not a path,
  # and lib.fileset accepts only paths: convert once and derive every entry from the path.
  caudioRoot = /. + builtins.unsafeDiscardStringContext caudioSrc.outPath;
  src = pkgs.lib.fileset.toSource {
    root = caudioRoot;
    fileset = pkgs.lib.fileset.unions [
      (caudioRoot + "/Cargo.lock")
      (caudioRoot + "/Cargo.toml")
      (caudioRoot + "/src")
      (caudioRoot + "/tests")
    ];
  };

  commonArgs = {
    pname = "nixaudio";
    version = "0.2.0";
    inherit src;

    # Both buildPackage and buildDepsOnly consume this: the former runs the real unit/integration
    # suite, while the latter precompiles its dev dependencies and test targets for reuse.
    doCheck = true;

    # Crane vendors the checked-in Cargo.lock and passes --locked. A dependency update therefore
    # remains an explicit lock-file change, exactly as it was under buildRustPackage.
    strictDeps = true;
  };

  # This derivation is keyed by dependency-relevant Cargo inputs rather than the application
  # sources. Ordinary edits under src/ or tests/ reuse its compiled target directory.
  cargoArtifacts = craneLib.buildDepsOnly commonArgs;
in
craneLib.buildPackage (commonArgs // {
  inherit cargoArtifacts;

  # tests/daemon.rs starts a real nixaudiod on a private session bus, so the sandbox needs a
  # dbus-daemon. Everything else those tests reach for -- the fake pw-dump, pw-link, wpctl and
  # jacktrip -- is a shell script in tests/fixtures/bin, and `timeout` comes from stdenv.
  nativeCheckInputs = [ pkgs.dbus ];

  # Exposed for the packaging check and for downstream checks that need to share this exact
  # dependency build rather than compiling a second target directory.
  passthru = { inherit cargoArtifacts; };

  # These programs deliberately remain unwrapped. On Arch they must talk to the distro's running
  # PipeWire with the distro's pw-dump/wpctl/pw-link/pactl. The service planes provide their PATH;
  # baking a second nixpkgs PipeWire into this package would create the split-brain install the
  # backend module is designed to prevent.
  meta = {
    description = "Semantic PipeWire control plane and StatusNotifier frontend";
    license = with pkgs.lib.licenses; [ mit asl20 ];
    platforms = pkgs.lib.platforms.linux;
    mainProgram = "nixaudioctl";
  };
})
