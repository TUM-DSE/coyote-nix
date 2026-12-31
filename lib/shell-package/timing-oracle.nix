# The linked timing oracle and its gate.
scope:
let
  inherit (scope)
    boardProfile
    copyPreviousStageSetup
    coyoteRoot
    effectiveShellClockFrequency
    generateRegionStatic
    hwSource
    installCheckpointReports
    missingOracleArtifact
    mkStage
    pkgs
    pname
    provenance
    selectedStaticCheckpoint
    selectedStaticPath
    shellCmakeFlags
    synth
    timingOraclePolicy
    version
    xilinxVersion
    ;
in
rec {
  timingOracleMetadata = pkgs.writeText "${pname}-timing-oracle-package.json" (
    builtins.toJSON {
      schemaVersion = 1;
      api = "coyote-nix.timing-oracle/v1";
      kind = "coyote-shell-timing-oracle";
      predictiveOnly = true;
      inherit version xilinxVersion;
      board = boardProfile.board;
      platform = boardProfile.platform;
      fpgaArchitecture = boardProfile.fpgaArchitecture;
      fpgaPart = boardProfile.fpgaPart;
      policy = timingOraclePolicy;
      provenance = {
        coyoteSource = toString coyoteRoot;
        hardwareSource = toString hwSource;
        staticPath = selectedStaticPath;
        staticCheckpoint = selectedStaticCheckpoint;
        staticCheckpointGeneratedForTopology = generateRegionStatic;
        shellClockFrequencyMHz = effectiveShellClockFrequency;
        staticCheckpointClockFrequencyMHz =
          if generateRegionStatic then effectiveShellClockFrequency else null;
        caller = provenance;
      };
    }
  );

  timingOracleStage = mkStage {
    pname = "${pname}-timing-oracle";
    board = boardProfile;
    inherit xilinxVersion;
    cmakeFlags = shellCmakeFlags;
    preBuildSetup = copyPreviousStageSetup synth { };
    buildCommands = [
      "make project"
      "make timing_oracle"
    ];
    expectedPaths = [
      "checkpoints/timing_oracle/shell_linked.dcp"
      "checkpoints/timing_oracle/shell_opted.dcp"
      "reports/timing_oracle/complete"
      "reports/timing_oracle/summary.json"
      "reports/timing_oracle/post_opt_qor_assessment.rpt"
    ];
    nativeBuildInputs = [
      pkgs.bash
      pkgs.jq
    ];
    extraInstallPhase = ''
      ${installCheckpointReports {
        copyAllCheckpoints = true;
        copyAllReports = true;
      }}
      mkdir -p "$out/metadata"
      bash ${../../nix/tools/check-timing-oracle-result.sh} --validate-only \
        "$out/reports/timing_oracle/summary.json"
      if jq -e '.postPlace != null' \
          "$out/reports/timing_oracle/summary.json" >/dev/null; then
        for artifact in \
          checkpoints/timing_oracle/shell_placed_runtime_optimized.dcp \
          reports/timing_oracle/post_place_qor_assessment.rpt \
          reports/timing_oracle/post_place_utilization.rpt \
          reports/timing_oracle/post_place_timing_summary.rpt; do
          if [ ! -f "$out/$artifact" ]; then
            echo "${missingOracleArtifact}" >&2
            exit 1
          fi
        done
      fi
      jq -s '.[0] + { package: .[1] }' \
        "$out/reports/timing_oracle/summary.json" \
        ${timingOracleMetadata} \
        > "$out/metadata/timing-oracle.json"
      jq -r '.classification' "$out/metadata/timing-oracle.json" \
        > "$out/metadata/classification"
    '';
    extraAttrs = {
      passthru.coyoteTimingOracle = {
        schemaVersion = 1;
        api = "coyote-nix.timing-oracle/v1";
        inherit (boardProfile) board fpgaArchitecture fpgaPart;
        inherit xilinxVersion;
        policy = timingOraclePolicy;
        metadata = "metadata/timing-oracle.json";
        classification = "metadata/classification";
      };
    };
    description = "Coyote ${boardProfile.platform} predictive shell timing oracle";
  };

  timingOracleGate =
    pkgs.runCommand "${pname}-timing-oracle-gate"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
      }
      ''
        summary=${timingOracleStage}/metadata/timing-oracle.json
        COYOTE_TIMING_ORACLE_PATH=${timingOracleStage} \
          bash ${../../nix/tools/check-timing-oracle-result.sh} "$summary"
        mkdir -p "$out/metadata"
        cp "$summary" "$out/metadata/timing-oracle.json"
        cp ${timingOracleStage}/metadata/classification "$out/metadata/classification"
      '';
}
