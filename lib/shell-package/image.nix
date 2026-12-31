# The final shell image: bitgen and the installed shell package.
scope:
let
  inherit (scope)
    boardProfile
    checkedImplementationCores
    checkedIncrementalReference
    contract
    copyPreviousStageSetup
    dynamic
    dynamicInputs
    dynamicLink
    dynamicOpt
    dynamicPlace
    dynamicRoute
    dynamicValidate
    dynamicValidationGate
    finalBitgenCommand
    generateRegionStatic
    imageStageHelpers
    incrementalGate
    incrementalOpt
    incrementalPlace
    incrementalRoute
    incrementalValidate
    installShellExport
    installValidationResult
    lib
    pkgs
    pname
    regionStaticSynthesis
    residentShellSynthesis
    routed
    shellCmakeFlags
    shellExpectedBitstreams
    staticSynthesisCmakeFlags
    synth
    synthesisAnalysisGate
    synthesisAnalysisPolicy
    synthesisAnalysisRaw
    synthesisAnalysisStage
    timingOracleGate
    timingOracleStage
    xilinxVersion
    ;
in
{
  final = imageStageHelpers.mkStage {
    inherit pname xilinxVersion;
    board = boardProfile;
    cores = checkedImplementationCores;
    checkTimingLog = false;
    cmakeFlags = shellCmakeFlags;
    preBuildSetup = copyPreviousStageSetup dynamic { };
    buildCommands = [
      (finalBitgenCommand shellExpectedBitstreams)
    ];
    expectedPaths = [
      "export.cmake"
      "checkpoints/shell_routed_locked.dcp"
    ]
    ++ map (artifact: "bitstreams/${artifact}") shellExpectedBitstreams;
    nativeBuildInputs = [ pkgs.jq ];
    extraInstallPhase = ''
      ${installShellExport}
      ${installValidationResult dynamicValidationGate}
    '';
    extraAttrs = {
      passthru.coyoteTwoStage = contract // {
        stages = {
          staticSynth = regionStaticSynthesis;
          staticSynthCmakeFlags = if generateRegionStatic then staticSynthesisCmakeFlags else [ ];
          inherit residentShellSynthesis synth dynamic;
          implementationInputs = dynamicInputs;
          link = dynamicLink;
          opt = dynamicOpt;
          place = dynamicPlace;
          route = dynamicRoute;
          validate = dynamicValidate;
          validationGate = dynamicValidationGate;
          finalize = dynamic;
          timingOracle = timingOracleStage;
          timingGate = timingOracleGate;
          incremental =
            if checkedIncrementalReference == null then
              null
            else
              {
                opt = incrementalOpt;
                place = incrementalPlace;
                route = incrementalRoute;
                validate = incrementalValidate;
                gate = incrementalGate;
              };
        }
        // lib.optionalAttrs synthesisAnalysisPolicy.enable {
          synthesisAnalysisRaw = synthesisAnalysisRaw;
          synthesisAnalysis = synthesisAnalysisStage;
          synthesisGate = synthesisAnalysisGate;
        }
        // lib.optionalAttrs (routed != null) { inherit routed; };
      };
    };
    description = "Reusable Coyote ${boardProfile.platform} PR shell export";
  };
}
