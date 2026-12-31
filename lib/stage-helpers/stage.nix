# The generic hardware stage: one Coyote CMake/Vivado step as a derivation.
scope:
let
  inherit (scope)
    baseCoyoteRoot
    coyoteRoot
    coyoteSourceDelta
    extraNativeBuildInputs
    hwSource
    pkgs
    requiresVitisHls
    strict
    tools
    version
    xilinxShareRoot
    xilinxShell
    ;
in
rec {
  lib = pkgs.lib;
  mkCoyoteHwStagePackage = import ../mkCoyoteHwStagePackage.nix;
  mkStage =
    {
      pname,
      board,
      xilinxVersion,
      cmakeFlags ? [ ],
      buildCommands ? [ ],
      expectedPaths ? [ ],
      preConfigureSetup ? "",
      preBuildSetup ? "",
      extraInstallPhase ? "",
      description ? "Coyote hardware build stage for ${board.platform}",
      nativeBuildInputs ? [ ],
      cores ? 8,
      checkTimingLog ? strict,
      extraAttrs ? { },
    }:
    mkCoyoteHwStagePackage {
      inherit
        pkgs
        tools
        coyoteRoot
        hwSource
        xilinxShell
        xilinxShareRoot
        pname
        version
        xilinxVersion
        cmakeFlags
        buildCommands
        expectedPaths
        preBuildSetup
        extraInstallPhase
        description
        cores
        checkTimingLog
        requiresVitisHls
        ;
      preConfigureSetup =
        lib.optionalString (coyoteSourceDelta != null) coyoteSourceDelta.verificationCommand
        + preConfigureSetup;
      nativeBuildInputs =
        nativeBuildInputs
        ++ extraNativeBuildInputs
        ++ lib.optionals (coyoteSourceDelta != null) [
          pkgs.git
          pkgs.python3
        ];
      extraAttrs = lib.recursiveUpdate extraAttrs {
        passthru.coyoteBuildSource = {
          api = "coyote-nix.coyote-build-source/v1";
          sourceDeltaVerified = coyoteSourceDelta != null;
          baseSource = toString baseCoyoteRoot;
          effectiveSource = toString coyoteRoot;
          baseCoyoteSourceId = builtins.hashString "sha256" (
            builtins.unsafeDiscardStringContext (toString baseCoyoteRoot)
          );
          coyoteSourceId = builtins.hashString "sha256" (
            builtins.unsafeDiscardStringContext (toString coyoteRoot)
          );
          coyoteSourceDeltaId = lib.mapNullable (delta: delta.contractId) coyoteSourceDelta;
        };
      };
      platform = board.platform;
      coyotePlatform = board.coyotePlatform;
    };
}
