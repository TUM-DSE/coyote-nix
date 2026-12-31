# The optional U280 incremental branch from an earlier build's routed
# checkpoint.
scope:
let
  inherit (scope)
    checkedImplementationEnforceTiming
    checkedIncrementalReference
    checkedStrict
    dynamicLink
    lib
    mkPhysicalStage
    mkValidationResult
    optFlags
    placeFlags
    pname
    routeFlags
    validateFlags
    ;
in
rec {
  # Experimental (U280): implement config 0 again, reusing placement and
  # routing from the routed config 0 checkpoint of an earlier build.
  incrementalReferenceSetup = reference: ''
    install -D -m0644 ${reference}/checkpoints/config_0/shell_routed_c0.dcp \
      "$build_dir/checkpoints/config_0/incremental_reference.dcp"
  '';
  incrementalOpt =
    if checkedIncrementalReference == null then
      null
    else
      mkPhysicalStage {
        name = "config_0_incremental";
        unit = "config_0";
        phase = "opt";
        predecessor = dynamicLink;
        inputPath = "checkpoints/config_0/shell_linked_c0.dcp";
        outputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        incrementalMode = "reference";
        extraPreBuildSetup = incrementalReferenceSetup checkedIncrementalReference;
        extraFlags = optFlags ++ [
          (lib.concatStrings [
            "-DIMPLEMENTATION_INCREMENTAL_REFERENCE_DCP:FILEPATH="
            "$build_dir/checkpoints/config_0/incremental_reference.dcp"
          ])
        ];
      };
  incrementalPlace =
    if incrementalOpt == null then
      null
    else
      mkPhysicalStage {
        name = "config_0_incremental";
        unit = "config_0";
        phase = "place";
        predecessor = incrementalOpt;
        inputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        outputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
        incrementalMode = "reference";
        extraFlags = placeFlags;
      };
  incrementalRoute =
    if incrementalPlace == null then
      null
    else
      mkPhysicalStage {
        name = "config_0_incremental";
        unit = "config_0";
        phase = "route";
        predecessor = incrementalPlace;
        inputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
        outputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
        incrementalMode = "reference";
        extraFlags = routeFlags;
      };
  incrementalValidate =
    if incrementalRoute == null then
      null
    else
      mkPhysicalStage {
        name = "config_0_incremental";
        unit = "config_0";
        phase = "validate";
        predecessor = incrementalRoute;
        inputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
        outputPath = "checkpoints/config_0/shell_routed_c0.dcp";
        incrementalMode = "reference";
        extraFlags = validateFlags "config_0_incremental_routed_shell";
      };
  incrementalGate =
    if incrementalValidate == null then
      null
    else
      mkValidationResult {
        pname = "${pname}-incremental-validation";
        stage = incrementalValidate;
        validationPath = "reports/config_0/validation.json";
        strict = checkedStrict;
        timingEnforced = checkedImplementationEnforceTiming;
      };
}
