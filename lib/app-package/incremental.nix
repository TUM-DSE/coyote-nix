# The optional U280 incremental branch from an earlier build's routed
# checkpoint.
scope:
let
  inherit (scope)
    checkedIncrementalReference
    implementationDirectives
    lib
    link
    mkAppValidationResult
    mkPhysicalStage
    optFlags
    placeFlags
    routeFlags
    validateFlags
    ;
in
rec {
  # Experimental (U280): implement the application again, reusing placement
  # and routing from the routed checkpoint of an earlier build.
  incrementalReferenceSetup = reference: ''
    install -D -m0644 ${reference}/checkpoints/config_0/shell_routed_c0.dcp \
      "$build_dir/checkpoints/config_0/incremental_reference.dcp"
  '';

  incrementalOpt =
    if checkedIncrementalReference == null then
      null
    else
      mkPhysicalStage {
        phase = "opt";
        stageName = "incremental-opt";
        predecessor = link;
        inputPath = "checkpoints/config_0/shell_linked_c0.dcp";
        outputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        incrementalMode = "reference";
        extraFlags = optFlags ++ [
          (lib.concatStrings [
            "-DIMPLEMENTATION_INCREMENTAL_REFERENCE_DCP:FILEPATH="
            "$build_dir/checkpoints/config_0/incremental_reference.dcp"
          ])
        ];
        extraPreBuildSetup = incrementalReferenceSetup checkedIncrementalReference;
      };

  incrementalPlace =
    if incrementalOpt == null then
      null
    else
      mkPhysicalStage {
        phase = "place";
        stageName = "incremental-place";
        predecessor = incrementalOpt;
        inputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        outputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
        incrementalMode = "reference";
        extraFlags = placeFlags implementationDirectives.place implementationDirectives.physOpt;
      };

  incrementalRoute =
    if incrementalPlace == null then
      null
    else
      mkPhysicalStage {
        phase = "route";
        stageName = "incremental-route";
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
        phase = "validate";
        stageName = "incremental-validate";
        predecessor = incrementalRoute;
        inputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
        outputPath = "checkpoints/config_0/shell_routed_c0.dcp";
        incrementalMode = "reference";
        extraFlags = validateFlags;
      };

  incrementalGate =
    if incrementalValidate == null then
      null
    else
      mkAppValidationResult "incremental-validation" incrementalValidate;
}
