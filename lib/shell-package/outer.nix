# The outer shell: link, opt, place, route and validate (U280).
scope:
let
  inherit (scope)
    boardProfile
    checkedImplementationCores
    checkedImplementationEnforceTiming
    checkedImplementationTopology
    checkedStrict
    checkedSubdivisionReference
    combineOptPlace
    effectiveStaticPath
    hasSubdivisionParent
    importStageFiles
    installReports
    mkInputBundle
    mkPhysicalStage
    mkStage
    mkValidationResult
    optFlags
    placeFlags
    pname
    routeFlags
    shellImplementationBaseFlags
    synth
    synthesizedCheckpoints
    validateFlags
    xilinxVersion
    ;
in
rec {
  outerInputs =
    if hasSubdivisionParent && checkedSubdivisionReference == null then
      mkInputBundle {
        name = "shell";
        commands = ''
          cp ${effectiveStaticPath}/static_routed_locked_${boardProfile.platform}.dcp \
            "$out/checkpoints/static_routed_locked_${boardProfile.platform}.dcp"
          cp ${synth}/checkpoints/shell/shell_synthed.dcp "$out/checkpoints/shell/"
          bash ${../../nix/tools/copy-config-region-checkpoints.sh} \
            ${synth}/checkpoints/config_0 "$out/checkpoints/config_0" \
            ${toString checkedImplementationTopology.regions}
        '';
      }
    else
      null;

  outerLink =
    if outerInputs == null then
      null
    else
      mkStage {
        pname = "${pname}-shell-link";
        board = boardProfile;
        inherit xilinxVersion;
        cores = checkedImplementationCores;
        cmakeFlags = shellImplementationBaseFlags ++ [ "-DSTATIC_PATH=${outerInputs}/checkpoints" ];
        preBuildSetup = importStageFiles {
          previousStage = outerInputs;
          paths = synthesizedCheckpoints;
        };
        buildCommands = [ "vivado -mode tcl -source \"$build_dir/link.tcl\" -notrace" ];
        expectedPaths = [ "checkpoints/shell_linked.dcp" ];
        extraInstallPhase = ''
          mkdir -p "$out/checkpoints"
          cp "$build_dir/checkpoints/shell_linked.dcp" "$out/checkpoints/"
          ${installReports "reports"}
        '';
      };

  outerOpt =
    if outerLink == null || combineOptPlace then
      null
    else
      mkPhysicalStage {
        name = "shell";
        unit = "shell";
        phase = "opt";
        predecessor = outerLink;
        inputPath = "checkpoints/shell_linked.dcp";
        outputPath = "checkpoints/shell_opted.dcp";
        extraFlags = optFlags;
      };
  outerPlace =
    if outerLink == null then
      null
    else
      mkPhysicalStage {
        name = "shell";
        unit = "shell";
        phase = "place";
        predecessor = if combineOptPlace then outerLink else outerOpt;
        inputPath =
          if combineOptPlace then "checkpoints/shell_linked.dcp" else "checkpoints/shell_opted.dcp";
        outputPath = "checkpoints/shell_phys_opted.dcp";
        extraFlags = placeFlags;
      };
  outerRoute =
    if outerPlace == null then
      null
    else
      mkPhysicalStage {
        name = "shell";
        unit = "shell";
        phase = "route";
        predecessor = outerPlace;
        inputPath = "checkpoints/shell_phys_opted.dcp";
        outputPath = "checkpoints/shell_routed_unvalidated.dcp";
        extraFlags = routeFlags;
      };
  outerValidate =
    if outerRoute == null then
      null
    else
      mkPhysicalStage {
        name = "shell";
        unit = "shell";
        phase = "validate";
        predecessor = outerRoute;
        inputPath = "checkpoints/shell_routed_unvalidated.dcp";
        outputPath = "checkpoints/shell_routed.dcp";
        extraFlags = validateFlags "routed_shell";
      };
  outerValidationGate =
    if outerValidate == null then
      null
    else
      mkValidationResult {
        pname = "${pname}-shell-validation";
        stage = outerValidate;
        validationPath = "reports/validation.json";
        strict = checkedStrict;
        timingEnforced = checkedImplementationEnforceTiming;
      };
  routed = outerValidationGate;
}
