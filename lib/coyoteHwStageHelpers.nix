{
  pkgs,
  tools,
  coyoteRoot,
  baseCoyoteRoot ? coyoteRoot,
  coyoteSourceDelta ? null,
  hwSource,
  xilinxShareRoot,
  xilinxShell ? null,
  version ? "0.1.0",
  requiresVitisHls ? true,
  # Added to every stage's nativeBuildInputs.
  extraNativeBuildInputs ? [ ],
  # Default for stages' checkTimingLog: fail a stage whose Vivado log reports
  # unmet timing constraints.
  strict ? false,
}:

let
  # The arguments and every helper, by name. Each file below adds its helpers;
  # they may use each other's through scope.
  scope = pkgs.lib.fix (
    scope:
    {
      inherit
        pkgs
        tools
        coyoteRoot
        baseCoyoteRoot
        coyoteSourceDelta
        hwSource
        xilinxShareRoot
        xilinxShell
        version
        requiresVitisHls
        extraNativeBuildInputs
        strict
        ;
    }
    // import ./stage-helpers/stage.nix scope
    // import ./stage-helpers/elaboration.nix scope
    // import ./stage-helpers/protected-static.nix scope
    // import ./stage-helpers/stage-files.nix scope
    // import ./stage-helpers/validation.nix scope
    // import ./stage-helpers/placement.nix scope
    // import ./stage-helpers/bitgen.nix scope
  );
in
{
  inherit (scope)
    mkStage
    appElaborationTool
    protectedStaticIntegrityTool
    mkProtectedStaticIntegrityGate
    mkAppElaborationStage
    placementDiagnosisTool
    importStageFiles
    mkValidationResult
    installValidationResult
    mkPlacementDiagnosis
    mkPlacementRecommendation
    copyPreviousStageSetup
    installCheckpointReports
    installFinalReportsAndArtifacts
    finalBitgenCommand
    writeArtifactManifest
    ;
}
