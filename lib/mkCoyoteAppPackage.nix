{
  pkgs,
  tools,
  coyoteRoot,
  userProjectCoyoteSource ? null,
  hwSource,
  xilinxShareRoot,
  xilinxShell ? null,
  requiresVitisHls ? true,
  pname,
  version ? "0.1.0",
  shellPackage,
  board ? null,
  cmakeFlags ? [ ],
  provenance ? { },
  implementation ? { },
  enableElaboration ? false,
  # Fail the build when validation (routing, bitstream DRC, timing) fails.
  # Otherwise the partial bitstreams are built anyway and
  # metadata/validation.json records the result.
  strict ? false,
  # Tools for the application's own generators, added to every stage.
  nativeBuildInputs ? [ ],
  # Regions this application implements (V80 only). null implements every
  # region against the locked shell. A list of region indices implements only
  # those; every other region keeps the module, placement, and routing of the
  # shell's routed configuration 0, locked, and only the listed regions'
  # partials are written.
  rebuildRegions ? null,
  # Also write a full device image of the application configuration under
  # bitstreams/config_0/full_image/ (V80 only).
  writeFullImage ? false,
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
        coyoteRoot
        userProjectCoyoteSource
        hwSource
        xilinxShareRoot
        xilinxShell
        requiresVitisHls
        pname
        version
        shellPackage
        board
        cmakeFlags
        provenance
        implementation
        enableElaboration
        strict
        nativeBuildInputs
        rebuildRegions
        writeFullImage
        ;
    }
    // import ./app-package/shell-input.nix scope
    // import ./app-package/options.nix scope
    // import ./app-package/regions.nix scope
    // import ./app-package/metadata.nix scope
    // import ./app-package/synthesis.nix scope
    // import ./app-package/source-integrity.nix scope
    // import ./app-package/physical.nix scope
    // import ./app-package/incremental.nix scope
    // import ./app-package/placement-portfolio.nix scope
    // import ./app-package/image.nix scope
  );
in
scope.final
