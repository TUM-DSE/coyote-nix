# Building blocks of the physical stages: the stage helpers, input bundles
# and one phase of Coyote's physical_stage flow.
scope:
let
  inherit (scope)
    boardProfile
    checkedImplementationCores
    collectPhysicalQorAssessment
    combineOptPlace
    coyoteRoot
    hwSource
    imageTools
    implementationDirectives
    lib
    pkgs
    pname
    regionIds
    requiresVitisHls
    routeCores
    shellImplementationBaseFlags
    strict
    tools
    validationTimingFlag
    version
    xilinxShareRoot
    xilinxShell
    xilinxVersion
    ;
in
rec {
  stageHelpersFor =
    stageTools:
    import ../coyoteHwStageHelpers.nix {
      inherit
        pkgs
        coyoteRoot
        hwSource
        xilinxShareRoot
        xilinxShell
        version
        requiresVitisHls
        strict
        ;
      tools = stageTools;
    };
  stageHelpers = stageHelpersFor tools;
  imageStageHelpers = stageHelpersFor imageTools;

  inherit (stageHelpers)
    copyPreviousStageSetup
    finalBitgenCommand
    importStageFiles
    installCheckpointReports
    installValidationResult
    mkStage
    mkValidationResult
    writeArtifactManifest
    ;

  # Collects the checkpoints a link stage starts from.
  mkInputBundle =
    { name, commands }:
    pkgs.runCommand "${pname}-${name}-inputs" { } ''
      mkdir -p "$out/checkpoints/shell" "$out/checkpoints/config_0"
      ${commands}
    '';

  synthesizedCheckpoints = [
    "checkpoints/shell/shell_synthed.dcp"
  ]
  ++ map (region: "checkpoints/config_0/user_synthed_c0_${toString region}.dcp") regionIds;

  # Copies a stage's reports, which not every stage writes.
  installReports = directory: ''
    mkdir -p "$out/${directory}"
    if [ -d "$build_dir/${directory}" ]; then
      cp -a "$build_dir/${directory}/." "$out/${directory}/"
    fi
  '';

  # One Vivado implementation phase (opt, place, route or validate) of Coyote's
  # physical_stage target, starting from the predecessor's output checkpoint.
  mkPhysicalStage =
    {
      name,
      unit,
      phase,
      predecessor,
      inputPath,
      outputPath,
      extraFlags,
      incrementalMode ? "none",
      extraPreBuildSetup ? "",
    }:
    let
      reportPrefix = if phase == "validate" then "shell" else "shell_${phase}";
      reportDirectory = if unit == "config_0" then "reports/config_0" else "reports";
      reportSuffix = if unit == "config_0" then "_c0" else "";
      physicalPath = "${reportDirectory}/${reportPrefix}_physical${reportSuffix}.json";
    in
    mkStage {
      pname = "${pname}-${name}-${phase}";
      board = boardProfile;
      inherit xilinxVersion;
      cores = routeCores phase checkedImplementationCores;
      checkTimingLog = false;
      cmakeFlags =
        shellImplementationBaseFlags
        ++ [
          "-DIMPLEMENTATION_PHASE:STRING=${phase}"
          "-DIMPLEMENTATION_INPUT_DCP:FILEPATH=$build_dir/${inputPath}"
          "-DIMPLEMENTATION_OUTPUT_DCP:FILEPATH=$build_dir/${outputPath}"
          (lib.concatStrings [
            "-DIMPLEMENTATION_COMPLETION_PATH:FILEPATH="
            "$build_dir/checkpoints/${name}_${phase}_complete"
          ])
          "-DIMPLEMENTATION_REPORT_DIR:PATH=$build_dir/${reportDirectory}"
          "-DIMPLEMENTATION_REPORT_SUFFIX:STRING=${reportSuffix}"
          (lib.concatStrings [
            "-DIMPLEMENTATION_VALIDATION_SUMMARY:FILEPATH="
            "$build_dir/${reportDirectory}/validation.json"
          ])
          "-DIMPLEMENTATION_TELEMETRY_PATH:FILEPATH=$build_dir/${physicalPath}"
        ]
        ++ lib.optionals (incrementalMode != "none") [
          "-DIMPLEMENTATION_INCREMENTAL_MODE:STRING=${incrementalMode}"
        ]
        ++ extraFlags;
      preBuildSetup = ''
        ${importStageFiles {
          previousStage = predecessor;
          paths = [ inputPath ];
        }}
        ${extraPreBuildSetup}
        ${lib.optionalString
          (
            !collectPhysicalQorAssessment
            && builtins.elem phase [
              "opt"
              "place"
            ]
          )
          ''
            chmod u+w "$build_dir/base.tcl" "$build_dir/physical_stage.tcl"
            ${pkgs.python3}/bin/python3 \
              ${../../nix/tools/patch-u280-vivado-2023.2-physical-stage.py} \
              "$build_dir/base.tcl" "$build_dir/physical_stage.tcl"
          ''
        }
      '';
      buildCommands = [ "make physical_stage" ];
      expectedPaths = [
        outputPath
        "checkpoints/${name}_${phase}_complete"
        physicalPath
      ]
      ++ lib.optionals (phase == "validate") [ "${reportDirectory}/validation.json" ];
      extraInstallPhase = ''
        mkdir -p "$out/$(dirname ${outputPath})"
        cp "$build_dir/${outputPath}" "$out/${outputPath}"
        ${installReports reportDirectory}
      '';
    };

  optFlags = [ "-DIMPLEMENTATION_OPT_DIRECTIVE:STRING=${implementationDirectives.opt}" ];
  placeFlags = lib.optionals combineOptPlace optFlags ++ [
    "-DIMPLEMENTATION_PLACE_DIRECTIVE:STRING=${implementationDirectives.place}"
    "-DIMPLEMENTATION_PHYS_OPT_DIRECTIVE:STRING=${implementationDirectives.physOpt}"
  ];
  routeFlags = [
    "-DIMPLEMENTATION_ROUTE_DIRECTIVE:STRING=${implementationDirectives.route}"
    (lib.concatStrings [
      "-DIMPLEMENTATION_POST_ROUTE_PHYS_OPT_DIRECTIVE:STRING="
      "${implementationDirectives.postRoutePhysOpt}"
    ])
    "-DIMPLEMENTATION_FINAL_ROUTE_DIRECTIVE:STRING=${implementationDirectives.finalRoute}"
  ];
  validateFlags = label: [
    "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=${validationTimingFlag}"
    "-DIMPLEMENTATION_LABEL:STRING=${label}"
    "-DIMPLEMENTATION_DRC_NAME:STRING=${label}_bitstream_checks"
  ];
}
