# Configuration 0 inside the shell: dynamic link with the grey box,
# place, route, validate and the DFX finalize stage.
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
    copyPreviousStageSetup
    effectiveStaticRoutedCheckpoint
    greyboxApplications
    hasSubdivisionParent
    implementationPcieGeneration
    importStageFiles
    installReports
    lib
    mkInputBundle
    mkPhysicalStage
    mkStage
    mkValidationResult
    optFlags
    outerValidate
    outerValidationGate
    pkgs
    placeFlags
    pname
    routeFlags
    selectedStaticCheckpoint
    shellImplementationBaseFlags
    subdivisionCheckpoint
    synth
    synthesizedCheckpoints
    validateFlags
    xilinxVersion
    ;
in
rec {
  staticSynthesizedCheckpoint = lib.concatStrings [
    "checkpoints/static_synthed_${boardProfile.platform}"
    "_gen${toString implementationPcieGeneration}.dcp"
  ];
  dynamicInputs = mkInputBundle {
    name = "config_0";
    commands = ''
      ${
        lib.optionalString (outerValidate != null) ''
          test -e ${outerValidationGate}/metadata/outcome
          cp ${outerValidate}/checkpoints/shell_routed.dcp "$out/checkpoints/"
        ''
      }${
        lib.optionalString (checkedSubdivisionReference != null) ''
          ${pkgs.python3}/bin/python3 ${../../nix/tools/check-subdivision-reference.py} \
            ${lib.escapeShellArg "${checkedSubdivisionReference.checkpoint}"} \
            ${checkedSubdivisionReference.checkpointSha256} \
            ${lib.escapeShellArg "${checkedSubdivisionReference.staticCheckpoint}"} \
            ${checkedSubdivisionReference.staticCheckpointSha256} \
            ${lib.escapeShellArg effectiveStaticRoutedCheckpoint}
          cp ${subdivisionCheckpoint} "$out/checkpoints/shell_routed.dcp"
        ''
      }
      cp ${synth}/checkpoints/shell/shell_synthed.dcp "$out/checkpoints/shell/"
      bash ${../../nix/tools/copy-config-region-checkpoints.sh} \
        ${synth}/checkpoints/config_0 "$out/checkpoints/config_0" \
        ${toString checkedImplementationTopology.regions}
      ${lib.optionalString (boardProfile.fpgaArchitecture == "versal") ''
        cp ${selectedStaticCheckpoint} \
          "$out/${staticSynthesizedCheckpoint}"
      ''}
    '';
  };
  greyboxScript = pkgs.writeText "coyote-greybox-applications.tcl" ''
    set dcp checkpoints/config_0/shell_linked_c0.dcp
    open_checkpoint $dcp
    set cells [get_cells -quiet inst_shell/inst_dynamic/inst_user_wrapper_*]
    if {[llength $cells] == 0} { error "no application partitions to grey-box" }
    foreach cell $cells {
      update_design -cell $cell -black_box
      update_design -cell $cell -buffer_ports
    }
    write_checkpoint -force $dcp
    # The inserted port buffers only accept new loads after a reload.
    close_design
    open_checkpoint $dcp
    source ${../../nix/tools/timing-greybox.tcl}
    foreach cell [get_cells inst_shell/inst_dynamic/inst_user_wrapper_*] {
      puts "coyote-nix: [coyote_timing_greybox $cell] outputs of $cell driven by registers"
    }
    write_checkpoint -force $dcp
  '';
  greyboxCommand = lib.concatStrings [
    "vivado -mode batch -nojournal -log greybox-applications.log"
    " -source ${greyboxScript}"
  ];
  dynamicLink = mkStage {
    pname = "${pname}-config-0-link";
    board = boardProfile;
    inherit xilinxVersion;
    cores = checkedImplementationCores;
    cmakeFlags =
      shellImplementationBaseFlags
      ++ lib.optionals (boardProfile.fpgaArchitecture == "versal") [
        "-DSTATIC_PATH=${dynamicInputs}/checkpoints"
      ];
    preBuildSetup = importStageFiles {
      previousStage = dynamicInputs;
      paths =
        synthesizedCheckpoints
        ++ lib.optionals hasSubdivisionParent [
          # the routed parent shell this subdivision starts from
          "checkpoints/shell_routed.dcp"
        ];
    };
    buildCommands = [ "make dynamic_link" ] ++ lib.optional greyboxApplications greyboxCommand;
    expectedPaths = [
      "checkpoints/dynamic_link_complete"
      "checkpoints/config_0/shell_linked_c0.dcp"
    ];
    extraInstallPhase = ''
      mkdir -p "$out/checkpoints/config_0"
      cp "$build_dir/checkpoints/config_0/shell_linked_c0.dcp" "$out/checkpoints/config_0/"
      ${installReports "reports/config_0"}
    '';
  };
  dynamicOpt =
    if combineOptPlace then
      null
    else
      mkPhysicalStage {
        name = "config_0";
        unit = "config_0";
        phase = "opt";
        predecessor = dynamicLink;
        inputPath = "checkpoints/config_0/shell_linked_c0.dcp";
        outputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        extraFlags = optFlags;
      };
  dynamicPlace = mkPhysicalStage {
    name = "config_0";
    unit = "config_0";
    phase = "place";
    predecessor = if combineOptPlace then dynamicLink else dynamicOpt;
    inputPath =
      if combineOptPlace then
        "checkpoints/config_0/shell_linked_c0.dcp"
      else
        "checkpoints/config_0/shell_opted_c0.dcp";
    outputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
    extraFlags = placeFlags;
  };
  dynamicRoute = mkPhysicalStage {
    name = "config_0";
    unit = "config_0";
    phase = "route";
    predecessor = dynamicPlace;
    inputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
    outputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
    extraFlags = routeFlags;
  };
  dynamicValidate = mkPhysicalStage {
    name = "config_0";
    unit = "config_0";
    phase = "validate";
    predecessor = dynamicRoute;
    inputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
    outputPath = "checkpoints/config_0/shell_routed_c0.dcp";
    extraFlags = validateFlags "config_0_routed_shell";
  };
  dynamicValidationGate = mkValidationResult {
    pname = "${pname}-dynamic-validation";
    stage = dynamicValidate;
    validationPath = "reports/config_0/validation.json";
    strict = checkedStrict;
    timingEnforced = checkedImplementationEnforceTiming;
  };

  dynamic = mkStage {
    pname = "${pname}-dynamic";
    board = boardProfile;
    inherit xilinxVersion;
    cores = checkedImplementationCores;
    checkTimingLog = false;
    cmakeFlags = shellImplementationBaseFlags ++ [ "-DIMPLEMENTATION_PHASE:STRING=finalize" ];
    preBuildSetup = ''
      test -e ${dynamicValidationGate}/metadata/outcome
      ${copyPreviousStageSetup dynamicValidate { }}
    '';
    buildCommands = [ "make dynamic_finalize" ];
    expectedPaths = [
      "checkpoints/config_0/shell_routed_c0.dcp"
      "checkpoints/shell_routed_locked.dcp"
      "checkpoints/dynamic_finalize_complete"
    ]
    ++ lib.optionals (boardProfile.fpgaArchitecture == "ultrascale_plus") [
      "checkpoints/shell_recombined.dcp"
    ]
    ++ lib.optionals (boardProfile.fpgaArchitecture == "versal") [ "checkpoints/shell_routed.dcp" ];
    extraInstallPhase = ''
      mkdir -p "$out/checkpoints/config_0"
      cp "$build_dir/checkpoints/config_0/shell_routed_c0.dcp" "$out/checkpoints/config_0/"
      cp "$build_dir/checkpoints/shell_routed_locked.dcp" "$out/checkpoints/"
      ${installReports "reports/config_0"}
      ${lib.optionalString (
        boardProfile.fpgaArchitecture == "ultrascale_plus"
      ) ''cp "$build_dir/checkpoints/shell_recombined.dcp" "$out/checkpoints/"''}
      ${lib.optionalString (
        boardProfile.fpgaArchitecture == "versal"
      ) ''cp "$build_dir/checkpoints/shell_routed.dcp" "$out/checkpoints/"''}
    '';
  };
}
