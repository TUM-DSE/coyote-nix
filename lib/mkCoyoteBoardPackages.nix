{
  pkgs,
  tools,
  coyoteRoot,
  userProjectCoyoteSource ? null,
  hwSource,
  xilinxShareRoot,
  xilinxShell ? null,
  requiresVitisHls ? true,
  # Tools for the hardware's own generators, added to every stage.
  nativeBuildInputs ? [ ],
  pnamePrefix,
  version ? "0.1.0",
  projectName ? pnamePrefix,
  boards,
  # Fail a build whose Vivado log reports unmet timing constraints. Otherwise
  # the bitstreams are built anyway.
  strict ? false,
}:

let
  # The arguments and every builder, by name. Each file below adds its part;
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
        nativeBuildInputs
        pnamePrefix
        version
        projectName
        boards
        strict
        ;
    }
    // import ./board-packages/sources.nix scope
    // import ./board-packages/simulation.nix scope
    // import ./board-packages/static-checkpoint.nix scope
    // import ./board-packages/u280.nix scope
    // import ./board-packages/v80.nix scope
    // import ./board-packages/boards.nix scope
  );
in
scope.lib.foldl' (acc: attrs: acc // attrs) { } scope.boardPackages
