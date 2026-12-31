# Resident-shell synthesis, the optional synthesis analysis and its gate,
# and the seed application's synthesis.
scope:
let
  inherit (scope)
    boardProfile
    copyPreviousStageSetup
    coyoteRoot
    hwSource
    installCheckpointReports
    mkStage
    pkgs
    pname
    provenance
    regionIds
    shellSynthesisCmakeFlags
    synthesisAnalysisPolicy
    version
    xilinxVersion
    ;
in
rec {
  residentShellSynthesis = mkStage {
    pname = "${pname}-resident-shell-synth";
    board = boardProfile;
    inherit xilinxVersion;
    cmakeFlags = shellSynthesisCmakeFlags;
    buildCommands = [
      "make project"
      "make shell_synthesis_checkpoint"
    ];
    expectedPaths = [
      "checkpoints/shell/shell_synthed.dcp"
    ];
    extraInstallPhase = installCheckpointReports {
      checkpointDirs = [ "shell" ];
      reportDirs = [ "shell" ];
    };
    description = "Coyote ${boardProfile.platform} resident-shell synthesis checkpoint";
  };

  synthesisAnalysisRaw = mkStage {
    pname = "${pname}-synthesis-analysis-raw";
    board = boardProfile;
    inherit xilinxVersion;
    cmakeFlags = shellSynthesisCmakeFlags;
    preBuildSetup = copyPreviousStageSetup residentShellSynthesis { };
    buildCommands = [
      "make project"
      "make synthesis_analysis"
    ];
    expectedPaths = [
      "checkpoints/shell/shell_synthed.dcp"
      "reports/synthesis_analysis/complete"
      "reports/synthesis_analysis/summary.json"
      "reports/synthesis_analysis/timing_summary.rpt"
      "reports/synthesis_analysis/check_timing.rpt"
      "reports/synthesis_analysis/utilization.rpt"
      "reports/synthesis_analysis/high_fanout_nets.rpt"
      "reports/synthesis_analysis/setup_paths.rpt"
      "reports/synthesis_analysis/hold_paths.rpt"
    ];
    nativeBuildInputs = [
      pkgs.bash
      pkgs.jq
    ];
    extraInstallPhase = ''
      ${installCheckpointReports {
        checkpointDirs = [ "shell" ];
        reportDirs = [
          "shell"
          "synthesis_analysis"
        ];
      }}
      mkdir -p "$out/metadata"
      install -m0644 \
        "$out/reports/synthesis_analysis/summary.json" \
        "$out/metadata/raw-analysis.json"
    '';
    description = "Coyote ${boardProfile.platform} fast resident-shell synthesis analysis";
  };

  synthesisAnalysisMetadata = pkgs.writeText "${pname}-synthesis-analysis-package.json" (
    builtins.toJSON {
      schemaVersion = 1;
      api = "coyote-nix.synthesis-analysis/v1";
      kind = "coyote-shell-synthesis-assessment-package";
      predictiveOnly = true;
      inherit version xilinxVersion;
      board = boardProfile.board;
      platform = boardProfile.platform;
      fpgaArchitecture = boardProfile.fpgaArchitecture;
      fpgaPart = boardProfile.fpgaPart;
      policy = synthesisAnalysisPolicy;
      provenance = {
        coyoteSource = toString coyoteRoot;
        hardwareSource = toString hwSource;
        caller = provenance;
      };
    }
  );
  maximumLogicLevelsArg =
    if synthesisAnalysisPolicy.maximumLogicLevels == null then
      "null"
    else
      toString synthesisAnalysisPolicy.maximumLogicLevels;
  synthesisAnalysisStage =
    pkgs.runCommand "${pname}-synthesis-analysis"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
        passthru.coyoteSynthesisAnalysis = {
          schemaVersion = 1;
          api = "coyote-nix.synthesis-analysis/v1";
          inherit (boardProfile) board fpgaArchitecture fpgaPart;
          inherit xilinxVersion;
          policy = synthesisAnalysisPolicy;
          metadata = "metadata/synthesis-analysis.json";
          classification = "metadata/classification";
          raw = synthesisAnalysisRaw;
        };
      }
      ''
        mkdir -p "$out/metadata"
        ln -s ${synthesisAnalysisRaw}/checkpoints "$out/checkpoints"
        ln -s ${synthesisAnalysisRaw}/reports "$out/reports"
        if [ -d ${synthesisAnalysisRaw}/logs ]; then
          ln -s ${synthesisAnalysisRaw}/logs "$out/logs"
        fi
        bash ${../../nix/tools/assess-synthesis-analysis-result.sh} \
          ${synthesisAnalysisRaw}/metadata/raw-analysis.json \
          "$TMPDIR/assessment.json" \
          '${toString synthesisAnalysisPolicy.rejectSetupWnsBelow}' \
          '${toString synthesisAnalysisPolicy.passSetupWnsAtLeast}' \
          '${maximumLogicLevelsArg}'
        jq -s '.[0] + { package: .[1] }' \
          "$TMPDIR/assessment.json" \
          ${synthesisAnalysisMetadata} \
          > "$out/metadata/synthesis-analysis.json"
        bash ${../../nix/tools/check-synthesis-assessment-result.sh} --validate-only \
          "$out/metadata/synthesis-analysis.json"
        jq -r '.classification' "$out/metadata/synthesis-analysis.json" \
          > "$out/metadata/classification"
      '';

  synthesisAnalysisGate =
    pkgs.runCommand "${pname}-synthesis-analysis-gate"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
      }
      ''
        assessment=${synthesisAnalysisStage}/metadata/synthesis-analysis.json
        COYOTE_SYNTHESIS_ANALYSIS_PATH=${synthesisAnalysisStage} \
          bash ${../../nix/tools/check-synthesis-assessment-result.sh} "$assessment"
        mkdir -p "$out/metadata"
        cp "$assessment" "$out/metadata/synthesis-analysis.json"
        cp ${synthesisAnalysisStage}/metadata/classification \
          "$out/metadata/classification"
      '';

  synthesisAnalysisReuseSetup = copyPreviousStageSetup residentShellSynthesis { };

  synth = mkStage {
    pname = "${pname}-synth";
    board = boardProfile;
    inherit xilinxVersion;
    cmakeFlags = shellSynthesisCmakeFlags;
    preBuildSetup = synthesisAnalysisReuseSetup;
    buildCommands = [
      "make project"
      "make synth"
    ];
    expectedPaths = [
      "export.cmake"
      "checkpoints/shell/shell_synthed.dcp"
    ]
    ++ map (region: "checkpoints/config_0/user_synthed_c0_${toString region}.dcp") regionIds;
    extraInstallPhase = installCheckpointReports {
      checkpointDirs = [
        "shell"
        "config_0"
      ];
      reportDirs = [
        "shell"
        "config_0"
      ];
    };
    description = "Coyote ${boardProfile.platform} PR shell synthesis stage";
  };
}
