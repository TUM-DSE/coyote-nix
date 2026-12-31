{
  pkgs,
  tools,
  # Tool instance for the final image (bitgen) stage only. Every other stage
  # keeps `tools`, so a declared tool-data overlay here does not change the
  # routed checkpoint or any earlier stage.
  imageTools ? tools,
  coyoteRoot,
  hwSource,
  xilinxShareRoot,
  xilinxShell ? null,
  requiresVitisHls ? true,
  pname,
  version ? "0.1.0",
  board,
  xilinxVersion,
  staticPath ? null,
  cmakeFlags ? [ ],
  provenance ? { },
  synthesisAnalysis ? { },
  timingOracle ? { },
  implementation ? { },
  # Fail the build when validation (routing, bitstream DRC, timing) fails.
  # Otherwise the bitstreams are built anyway and metadata/validation.json
  # records the result.
  strict ? false,
  subdivisionReference ? null,
  # Replace the seed application with a grey box (every port buffered by a
  # LUT) right after linking, so that Vivado places a partition pin for every
  # port the static region uses, not only for those the seed app happens to
  # use. Applications linked later can then use all of them.
  greyboxApplications ? false,
}:

let
  # The arguments and every stage, by name. Each file below adds its part;
  # the parts refer to each other through scope.
  scope = pkgs.lib.fix (
    scope:
    {
      inherit
        pkgs
        tools
        imageTools
        coyoteRoot
        hwSource
        xilinxShareRoot
        xilinxShell
        requiresVitisHls
        pname
        version
        board
        xilinxVersion
        staticPath
        cmakeFlags
        provenance
        synthesisAnalysis
        timingOracle
        implementation
        strict
        subdivisionReference
        greyboxApplications
        ;
    }
    // import ./shell-package/options.nix scope
    // import ./shell-package/settings.nix scope
    // import ./shell-package/static.nix scope
    // import ./shell-package/metadata.nix scope
    // import ./shell-package/synthesis.nix scope
    // import ./shell-package/timing-oracle.nix scope
    // import ./shell-package/physical.nix scope
    // import ./shell-package/outer.nix scope
    // import ./shell-package/dynamic.nix scope
    // import ./shell-package/incremental.nix scope
    // import ./shell-package/image.nix scope
  );
in
builtins.seq scope.checkedSubdivisionReference scope.final
