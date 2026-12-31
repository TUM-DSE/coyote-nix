# Checked arguments: board, subdivision reference, analysis and oracle
# policies, strictness and the timing policy.
scope:
let
  inherit (scope)
    board
    implementation
    pkgs
    strict
    subdivisionReference
    synthesisAnalysis
    timingOracle
    xilinxVersion
    ;
in
rec {
  lib = pkgs.lib;
  boardProfiles = import ../coyoteBoardProfiles.nix;
  boardProfile =
    boardProfiles.${board}
      or (throw "coyote-nix: mkCoyoteShellPackage supports only u280 and v80, not ${board}");
  combineOptPlace = board == "u280" && xilinxVersion == "2023.2";
  collectPhysicalQorAssessment = !combineOptPlace;
  checkedSubdivisionReference =
    if subdivisionReference == null then
      null
    else if board != "u280" then
      throw "coyote-nix: subdivisionReference supports only u280"
    else if
      !(builtins.isAttrs subdivisionReference)
      || !(subdivisionReference ? checkpoint)
      || !(subdivisionReference ? staticCheckpoint)
      || !(subdivisionReference ? checkpointSha256)
      || !(subdivisionReference ? staticCheckpointSha256)
    then
      throw (
        lib.concatStrings [
          "coyote-nix: subdivisionReference requires checkpoint, staticCheckpoint"
          " and their Sha256 fields"
        ]
      )
    else if
      !(builtins.all (hash: builtins.isString hash && builtins.match "[0-9a-f]{64}" hash != null) [
        subdivisionReference.checkpointSha256
        subdivisionReference.staticCheckpointSha256
      ])
    then
      throw "coyote-nix: subdivisionReference SHA256 values must be lowercase hexadecimal"
    else
      subdivisionReference;
  hasSubdivisionParent = boardProfile.fpgaArchitecture == "ultrascale_plus";
  subdivisionProvenance = lib.optionalAttrs (checkedSubdivisionReference != null) {
    subdivisionReference = {
      purpose = "pr_subdivide-only";
      checkpoint = toString checkedSubdivisionReference.checkpoint;
      staticCheckpoint = toString checkedSubdivisionReference.staticCheckpoint;
      inherit (checkedSubdivisionReference) checkpointSha256 staticCheckpointSha256;
    };
  };

  enShellPblock = if boardProfile.twoStage.enShellPblock then "1" else "0";
  isNumber = value: builtins.isInt value || builtins.isFloat value;
  synthesisAnalysisPolicy =
    let
      enable = synthesisAnalysis.enable or false;
      enforce = synthesisAnalysis.enforce or false;
      rejectSetupWnsBelow = synthesisAnalysis.rejectSetupWnsBelow or 0.0;
      passSetupWnsAtLeast = synthesisAnalysis.passSetupWnsAtLeast or 0.5;
      maximumLogicLevels = synthesisAnalysis.maximumLogicLevels or null;
      maxPaths = synthesisAnalysis.maxPaths or 100;
      maxFanoutNets = synthesisAnalysis.maxFanoutNets or 100;
    in
    if !builtins.isBool enable then
      throw "coyote-nix: synthesisAnalysis.enable must be a Boolean"
    else if !builtins.isBool enforce then
      throw "coyote-nix: synthesisAnalysis.enforce must be a Boolean"
    else if enforce && !enable then
      throw "coyote-nix: synthesisAnalysis.enforce requires synthesisAnalysis.enable"
    else if !isNumber rejectSetupWnsBelow then
      throw "coyote-nix: synthesisAnalysis.rejectSetupWnsBelow must be a number"
    else if !isNumber passSetupWnsAtLeast || passSetupWnsAtLeast < rejectSetupWnsBelow then
      throw (
        lib.concatStrings [
          "coyote-nix: synthesisAnalysis.passSetupWnsAtLeast must be a number"
          " at least as large as rejectSetupWnsBelow"
        ]
      )
    else if
      maximumLogicLevels != null && (!builtins.isInt maximumLogicLevels || maximumLogicLevels < 1)
    then
      throw "coyote-nix: synthesisAnalysis.maximumLogicLevels must be null or a positive integer"
    else if !builtins.isInt maxPaths || maxPaths < 1 then
      throw "coyote-nix: synthesisAnalysis.maxPaths must be a positive integer"
    else if !builtins.isInt maxFanoutNets || maxFanoutNets < 1 then
      throw "coyote-nix: synthesisAnalysis.maxFanoutNets must be a positive integer"
    else
      {
        inherit
          enable
          enforce
          rejectSetupWnsBelow
          passSetupWnsAtLeast
          maximumLogicLevels
          maxPaths
          maxFanoutNets
          ;
      };
  timingOraclePolicy =
    let
      enforce = timingOracle.enforce or false;
      rejectRqaBelow = timingOracle.rejectRqaBelow or 3;
      passRqaAtLeast = timingOracle.passRqaAtLeast or 4;
      maxPaths = timingOracle.maxPaths or 100;
    in
    if !builtins.isBool enforce then
      throw "coyote-nix: timingOracle.enforce must be a Boolean"
    else if !builtins.isInt rejectRqaBelow || rejectRqaBelow < 1 || rejectRqaBelow > 5 then
      throw "coyote-nix: timingOracle.rejectRqaBelow must be an integer from 1 through 5"
    else if
      !builtins.isInt passRqaAtLeast
      # from rejectRqaBelow through 5
      || passRqaAtLeast < rejectRqaBelow
      || passRqaAtLeast > 5
    then
      throw (
        lib.concatStrings [
          "coyote-nix: timingOracle.passRqaAtLeast must be an integer"
          " from rejectRqaBelow through 5"
        ]
      )
    else if !builtins.isInt maxPaths || maxPaths < 1 then
      throw "coyote-nix: timingOracle.maxPaths must be a positive integer"
    else
      {
        inherit
          enforce
          rejectRqaBelow
          passRqaAtLeast
          maxPaths
          ;
      };
  implementationEnforceTiming = implementation.enforceTiming or false;
  checkedImplementationEnforceTiming =
    if builtins.isBool implementationEnforceTiming then
      implementationEnforceTiming
    else
      throw "coyote-nix: implementation.enforceTiming must be a Boolean when specified";
  # Timing failures are reported but do not reject validation by default.
  # Explicit true opts into timing enforcement; routing and DRC remain enforced.
  validationTimingFlag = if checkedImplementationEnforceTiming then "1" else "0";
  # A strict build fails when validation fails; otherwise the bitstreams are
  # built anyway and carry the validation result.
  checkedStrict =
    if !builtins.isBool strict then
      throw "coyote-nix: strict must be a Boolean"
    else
      lib.warnIf (
        implementation ? signoffClassification
      ) "coyote-nix: implementation.signoffClassification is no longer used and is ignored" strict;
}
