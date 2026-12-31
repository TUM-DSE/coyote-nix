# The Coyote sources and their stage helpers. The static build uses
# coyoteRoot. The user-project build may use a checked source delta
# (U280 imported-static flow only).
scope:
let
  inherit (scope)
    boards
    coyoteRoot
    hwSource
    nativeBuildInputs
    pkgs
    requiresVitisHls
    strict
    tools
    userProjectCoyoteSource
    version
    xilinxShareRoot
    xilinxShell
    ;
in
rec {
  lib = pkgs.lib;

  enabledRequestedBoardNames = builtins.attrNames (
    lib.filterAttrs (_name: cfg: cfg.enable or true) boards
  );
  hasImportedU280 =
    enabledRequestedBoardNames == [ "u280" ] && (boards.u280.staticCheckpoint or null) != null;
  requestedUserProjectDelta =
    if userProjectCoyoteSource == null then
      null
    else
      import ../validateCoyoteSourceDelta.nix {
        inherit pkgs;
        baseSource = coyoteRoot;
        sourceDelta = userProjectCoyoteSource;
      };
  checkedUserProjectDelta =
    if requestedUserProjectDelta != null && !hasImportedU280 then
      throw (
        lib.concatStrings [
          "coyote-nix: a split user-project Coyote source is permitted only"
          " for a U280 imported-static flow"
        ]
      )
    else
      requestedUserProjectDelta;
  effectiveUserProjectCoyoteRoot =
    if checkedUserProjectDelta == null then coyoteRoot else checkedUserProjectDelta.source;

  staticStageHelpers = import ../coyoteHwStageHelpers.nix {
    inherit
      pkgs
      tools
      coyoteRoot
      hwSource
      xilinxShareRoot
      xilinxShell
      version
      requiresVitisHls
      ;
    extraNativeBuildInputs = nativeBuildInputs;
    inherit strict;
  };
  userProjectStageHelpers = import ../coyoteHwStageHelpers.nix {
    inherit
      pkgs
      tools
      hwSource
      xilinxShareRoot
      xilinxShell
      version
      requiresVitisHls
      ;
    extraNativeBuildInputs = nativeBuildInputs;
    inherit strict;
    coyoteRoot = effectiveUserProjectCoyoteRoot;
    baseCoyoteRoot = coyoteRoot;
    coyoteSourceDelta = checkedUserProjectDelta;
  };

  inherit (userProjectStageHelpers)
    copyPreviousStageSetup
    finalBitgenCommand
    installCheckpointReports
    installFinalReportsAndArtifacts
    mkAppElaborationStage
    mkProtectedStaticIntegrityGate
    mkStage
    ;
  staticMkStage = staticStageHelpers.mkStage;
}
