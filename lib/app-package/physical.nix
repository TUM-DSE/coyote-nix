# Link against the locked shell, then opt, place, route, validate and the
# validation gate.
scope:
let
  inherit (scope)
    appImplementationBaseFlags
    appSynthesizedCheckpoints
    boardProfile
    checkRetainedRegions
    checkedBaseCoyoteRoot
    checkedImplementationCores
    checkedImplementationEnforceTiming
    checkedRebuildRegions
    checkedStrict
    checkedUserProjectDelta
    collectPhysicalQorAssessment
    combineOptPlace
    effectiveLinkIntegrityExpectedPaths
    effectiveUserProjectCoyoteRoot
    hwSource
    implementationDirectives
    implementationInputs
    lib
    linkSourceIntegrity
    mkAppSourceIntegrity
    nativeBuildInputs
    pkgs
    pname
    requirePrVerify
    requiresVitisHls
    retainedRegionsLinkEvidence
    routeCores
    sha256Of
    shellPackage
    stageNativeBuildInputs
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
  stageHelpers = import ../coyoteHwStageHelpers.nix {
    inherit
      pkgs
      tools
      hwSource
      xilinxShareRoot
      xilinxShell
      version
      requiresVitisHls
      ;
    coyoteRoot = effectiveUserProjectCoyoteRoot;
    baseCoyoteRoot = checkedBaseCoyoteRoot;
    coyoteSourceDelta = checkedUserProjectDelta;
    extraNativeBuildInputs = nativeBuildInputs;
    inherit strict;
  };

  inherit (stageHelpers)
    finalBitgenCommand
    importStageFiles
    installCheckpointReports
    installValidationResult
    mkAppElaborationStage
    mkPlacementDiagnosis
    mkPlacementRecommendation
    mkProtectedStaticIntegrityGate
    mkStage
    mkValidationResult
    writeArtifactManifest
    ;

  # Copies a stage's reports, which not every stage writes.
  installReports = ''
    mkdir -p "$out/reports/config_0"
    if [ -d "$build_dir/reports/config_0" ]; then
      cp -a "$build_dir/reports/config_0/." "$out/reports/config_0/"
    fi
  '';

  link = mkStage {
    pname = "${pname}-link";
    board = boardProfile;
    inherit xilinxVersion;
    cores = checkedImplementationCores;
    cmakeFlags = appImplementationBaseFlags ++ [ "-DSHELL_PATH=${implementationInputs}" ];
    preBuildSetup = importStageFiles {
      previousStage = implementationInputs;
      paths = appSynthesizedCheckpoints;
    };
    buildCommands = [
      "make app_link"
    ]
    ++ lib.optionals (checkedUserProjectDelta != null) [ linkSourceIntegrity.command ];
    expectedPaths = [
      "checkpoints/app_link_complete"
      "checkpoints/config_0/shell_linked_c0.dcp"
    ]
    ++ effectiveLinkIntegrityExpectedPaths
    ++ lib.optionals (checkedRebuildRegions != null) [ retainedRegionsLinkEvidence ];
    nativeBuildInputs = stageNativeBuildInputs ++ [ pkgs.python3 ];
    # Coyote's app_link records partition-pin and protected-static comparisons.
    # REQUIRE_PR_VERIFY opts into rejecting compatibility findings; missing or
    # malformed evidence and mismatched parent inputs always fail.
    extraInstallPhase = ''
      ${lib.optionalString (checkedUserProjectDelta == null) ''
        integrity_summary="$build_dir/reports/config_0/app_link_integrity_c0.json"
        export_sha256="$(sha256sum ${implementationInputs}/export.cmake | cut -d ' ' -f 1)"
        checkpoint_sha256=${sha256Of "${implementationInputs}/checkpoints/shell_routed_locked.dcp"}
        bash ${../../nix/tools/check-app-link-integrity.sh} \
          "$integrity_summary" "$export_sha256" "$checkpoint_sha256" \
          ${if requirePrVerify then "1" else "0"}
      ''}

      ${
        lib.optionalString (checkedRebuildRegions != null) (
          checkRetainedRegions "link" "$build_dir/${retainedRegionsLinkEvidence}"
        )
      }mkdir -p "$out/checkpoints/config_0"
      cp "$build_dir/checkpoints/config_0/shell_linked_c0.dcp" \
        "$out/checkpoints/config_0/shell_linked_c0.dcp"
      ${installReports}
      ${lib.optionalString (checkedUserProjectDelta != null) ''
        expected_locked_sha256="$(jq -r '.compatibility.shellRoutedLockedDcpSha256' \
          ${shellPackage}/metadata/shell.json)"
        jq -e --arg expected "$expected_locked_sha256" \
          '.reference.checkpointSha256 == $expected' \
          "$build_dir/${linkSourceIntegrity.gatePath}" >/dev/null
        ${linkSourceIntegrity.install}
      ''}
    '';
    description = "Coyote ${boardProfile.platform} BUILD_APP link stage";
  };

  # One Vivado implementation phase (opt, place, route or validate) of Coyote's
  # physical_stage target, starting from the predecessor's output checkpoint.
  mkPhysicalStage =
    {
      phase,
      predecessor,
      inputPath,
      outputPath,
      extraFlags ? [ ],
      stageName ? phase,
      cores ? checkedImplementationCores,
      incrementalMode ? "none",
      extraPreBuildSetup ? "",
    }:
    let
      reportPrefix = if phase == "validate" then "shell" else "shell_${phase}";
      physicalPath = "reports/config_0/${reportPrefix}_physical_c0.json";
      sourceIntegrity =
        if
          checkedUserProjectDelta != null
          && builtins.elem phase [
            "place"
            "route"
          ]
        then
          mkAppSourceIntegrity phase outputPath
        else
          null;
    in
    mkStage {
      pname = "${pname}-${stageName}";
      board = boardProfile;
      inherit xilinxVersion;
      cores = routeCores phase cores;
      checkTimingLog = false;
      cmakeFlags =
        appImplementationBaseFlags
        ++ [
          "-DSHELL_PATH=${implementationInputs}"
          "-DIMPLEMENTATION_PHASE:STRING=${phase}"
          "-DIMPLEMENTATION_INPUT_DCP:FILEPATH=$build_dir/${inputPath}"
          "-DIMPLEMENTATION_OUTPUT_DCP:FILEPATH=$build_dir/${outputPath}"
          (lib.concatStrings [
            "-DIMPLEMENTATION_COMPLETION_PATH:FILEPATH="
            "$build_dir/checkpoints/config_0/${phase}_complete"
          ])
          "-DIMPLEMENTATION_REPORT_DIR:PATH=$build_dir/reports/config_0"
          "-DIMPLEMENTATION_REPORT_SUFFIX:STRING=_c0"
          "-DIMPLEMENTATION_LABEL:STRING=config_0_routed_application"
          "-DIMPLEMENTATION_DRC_NAME:STRING=config_0_bitstream_checks"
          "-DIMPLEMENTATION_VALIDATION_SUMMARY:FILEPATH=$build_dir/reports/config_0/validation.json"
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
      buildCommands = [
        "make physical_stage"
      ]
      ++ lib.optionals (sourceIntegrity != null) [ sourceIntegrity.command ];
      expectedPaths = [
        outputPath
        "checkpoints/config_0/${phase}_complete"
        physicalPath
      ]
      ++ lib.optionals (phase == "validate") [ "reports/config_0/validation.json" ]
      ++ lib.optionals (sourceIntegrity != null) sourceIntegrity.expectedPaths;
      nativeBuildInputs = stageNativeBuildInputs ++ [ pkgs.python3 ];
      extraInstallPhase = ''
        mkdir -p "$out/$(dirname ${outputPath})"
        cp "$build_dir/${outputPath}" "$out/${outputPath}"
        ${installReports}
        ${lib.optionalString (sourceIntegrity != null) sourceIntegrity.install}
      '';
      description = "Coyote ${boardProfile.platform} BUILD_APP ${phase} stage";
    };

  optFlags = [ "-DIMPLEMENTATION_OPT_DIRECTIVE:STRING=${implementationDirectives.opt}" ];
  placeFlags =
    placeDirective: physOptDirective:
    lib.optionals combineOptPlace optFlags
    ++ [
      "-DIMPLEMENTATION_PLACE_DIRECTIVE:STRING=${placeDirective}"
      "-DIMPLEMENTATION_PHYS_OPT_DIRECTIVE:STRING=${physOptDirective}"
    ];
  routeFlags = [
    "-DIMPLEMENTATION_ROUTE_DIRECTIVE:STRING=${implementationDirectives.route}"
    (lib.concatStrings [
      "-DIMPLEMENTATION_POST_ROUTE_PHYS_OPT_DIRECTIVE:STRING="
      "${implementationDirectives.postRoutePhysOpt}"
    ])
    "-DIMPLEMENTATION_FINAL_ROUTE_DIRECTIVE:STRING=${implementationDirectives.finalRoute}"
  ];
  validateFlags = [ "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=${validationTimingFlag}" ];

  opt =
    if combineOptPlace then
      null
    else
      mkPhysicalStage {
        phase = "opt";
        predecessor = link;
        inputPath = "checkpoints/config_0/shell_linked_c0.dcp";
        outputPath = "checkpoints/config_0/shell_opted_c0.dcp";
        extraFlags = optFlags;
      };

  place = mkPhysicalStage {
    phase = "place";
    predecessor = if combineOptPlace then link else opt;
    inputPath =
      if combineOptPlace then
        "checkpoints/config_0/shell_linked_c0.dcp"
      else
        "checkpoints/config_0/shell_opted_c0.dcp";
    outputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
    extraFlags = placeFlags implementationDirectives.place implementationDirectives.physOpt;
  };

  route = mkPhysicalStage {
    phase = "route";
    predecessor = place;
    inputPath = "checkpoints/config_0/shell_phys_opted_c0.dcp";
    outputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
    extraFlags = routeFlags;
  };

  validate = mkPhysicalStage {
    phase = "validate";
    predecessor = route;
    inputPath = "checkpoints/config_0/shell_routed_unvalidated_c0.dcp";
    outputPath = "checkpoints/config_0/shell_routed_c0.dcp";
    extraFlags = validateFlags;
  };

  mkAppValidationResult =
    name: stage:
    mkValidationResult {
      pname = "${pname}-${name}";
      inherit stage;
      validationPath = "reports/config_0/validation.json";
      strict = checkedStrict;
      timingEnforced = checkedImplementationEnforceTiming;
    };

  validationGate = mkAppValidationResult "validation" validate;
  routed = validationGate;
}
