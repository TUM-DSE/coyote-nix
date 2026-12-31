# Shell metadata, the exported shell contract and the passthru description.
scope:
let
  inherit (scope)
    boardProfile
    checkedImplementationCores
    checkedImplementationEnforceTiming
    checkedImplementationTopology
    checkedIncrementalReference
    checkedStrict
    combineOptPlace
    coyoteRoot
    dynamic
    dynamicInputs
    dynamicLink
    dynamicOpt
    dynamicPlace
    dynamicRoute
    dynamicValidate
    dynamicValidationGate
    effectiveShellClockFrequency
    generateRegionStatic
    hwSource
    implementationDirectives
    incrementalGate
    incrementalOpt
    incrementalPlace
    incrementalRoute
    incrementalValidate
    lib
    outerInputs
    outerLink
    outerOpt
    outerPlace
    outerRoute
    outerValidate
    outerValidationGate
    pkgs
    pname
    provenance
    residentShellSynthesis
    selectedStaticCheckpoint
    selectedStaticPath
    shellCmakeFlags
    shellExpectedBitstreams
    shellSynthesisCmakeFlags
    staticSynthesizedCheckpoint
    subdivisionProvenance
    synthesisAnalysisGate
    synthesisAnalysisPolicy
    synthesisAnalysisRaw
    synthesisAnalysisStage
    synthesizedCheckpoints
    timingOracleGate
    timingOraclePolicy
    timingOracleStage
    version
    writeArtifactManifest
    xilinxVersion
    ;
in
rec {
  shellMetadataBase = pkgs.writeText "${pname}-shell-metadata-base.json" (
    builtins.toJSON {
      schemaVersion = 1;
      api = "coyote-nix.two-stage/v1";
      kind = "coyote-shell";
      inherit version xilinxVersion;
      board = boardProfile.board;
      topology = checkedImplementationTopology;
      platform = boardProfile.platform;
      coyotePlatform = boardProfile.coyotePlatform;
      fpgaArchitecture = boardProfile.fpgaArchitecture;
      fpgaPart = boardProfile.fpgaPart;
      flow = {
        buildStatic = false;
        buildShell = true;
        buildApp = false;
        enPr = true;
        enShellPblock = boardProfile.twoStage.enShellPblock;
        stages = boardProfile.twoStage.shellStageNames;
      };
      partialArtifacts = {
        shellSupported = boardProfile.twoStage.supportsShellPartial;
        shellExtension = boardProfile.twoStage.shellPartialExtension;
        appExtension = boardProfile.twoStage.appPartialExtension;
      };
      compatibility = {
        algorithm = "sha256";
        identityInputs = [
          "schema"
          "board"
          "fpgaArchitecture"
          "xilinxVersion"
          "export.cmake sha256"
          "shell_routed_locked.dcp sha256"
        ];
      };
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
      }
      // subdivisionProvenance;
    }
  );

  installShellExport = ''
    mkdir -p "$out/checkpoints" "$out/reports" "$out/bitstreams" "$out/metadata"

    install -m0644 "$build_dir/export.cmake" "$out/export.cmake"
    cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
    if [ -d "$build_dir/reports" ]; then
      cp -r "$build_dir/reports/." "$out/reports/"
    fi
    cp -r "$build_dir/bitstreams/." "$out/bitstreams/"

    export_cmake_sha256="$(sha256sum "$out/export.cmake" | cut -d ' ' -f 1)"
    locked_dcp_sha256="$(sha256sum "$out/checkpoints/shell_routed_locked.dcp" | cut -d ' ' -f 1)"
    compatibility_id="$(
      printf '%s\0' \
        'coyote-nix-shell-v1' \
        '${boardProfile.board}' \
        '${boardProfile.fpgaArchitecture}' \
        '${xilinxVersion}' \
        "$export_cmake_sha256" \
        "$locked_dcp_sha256" \
        | sha256sum | cut -d ' ' -f 1
    )"

    ${writeArtifactManifest {
      roots = [
        "$out/export.cmake"
        "$out/checkpoints"
        "$out/reports"
        "$out/bitstreams"
      ];
      output = "$out/metadata/artifacts.json";
    }}

    jq \
      --arg compatibilityId "$compatibility_id" \
      --arg exportCmakeSha256 "$export_cmake_sha256" \
      --arg shellRoutedLockedDcpSha256 "$locked_dcp_sha256" \
      --slurpfile artifacts "$out/metadata/artifacts.json" \
      '.compatibility += {
        id: $compatibilityId,
        exportCmakeSha256: $exportCmakeSha256,
        shellRoutedLockedDcpSha256: $shellRoutedLockedDcpSha256
      } | .artifacts = $artifacts[0]' \
      ${shellMetadataBase} > "$out/metadata/shell-base.json"

    bash ${../../nix/tools/add-resident-service-metadata.sh} \
      "$out/export.cmake" \
      "$out/metadata/shell-base.json" \
      "$out/metadata/shell-resident.json"
    bash ${../../nix/tools/add-coprocessor-metadata.sh} \
      "$out/export.cmake" \
      "$out/metadata/shell-resident.json" \
      "$out/metadata/shell.json"
    jq -e --argjson regions '${toString checkedImplementationTopology.regions}' \
      '.topology.configurations == 1
       and .topology.regions == $regions
       and .applicationTopology.regionCount == $regions' \
      "$out/metadata/shell.json" >/dev/null
    rm "$out/metadata/shell-base.json" "$out/metadata/shell-resident.json"
    printf '%s\n' "$compatibility_id" > "$out/metadata/compatibility-id"
  '';

  contract = {
    schemaVersion = 1;
    api = "coyote-nix.two-stage/v1";
    kind = "shell";
    inherit version xilinxVersion;
    board = boardProfile.board;
    platform = boardProfile.platform;
    coyotePlatform = boardProfile.coyotePlatform;
    fpgaArchitecture = boardProfile.fpgaArchitecture;
    fpgaPart = boardProfile.fpgaPart;
    coyoteSource = toString coyoteRoot;
    hardwareSource = toString hwSource;
    enPr = true;
    enShellPblock = boardProfile.twoStage.enShellPblock;
    stageNames = boardProfile.twoStage.shellStageNames;
    expectedBitstreams = shellExpectedBitstreams;
    topology = checkedImplementationTopology;
    appPartialExtension = boardProfile.twoStage.appPartialExtension;
    metadataPath = "metadata/shell.json";
    compatibilityIdPath = "metadata/compatibility-id";
    validationPath = "metadata/validation.json";
    implementation = {
      enforceTiming = checkedImplementationEnforceTiming;
      timingPolicy = if checkedImplementationEnforceTiming then "enforce" else "warn";
    };
    staticPath = selectedStaticPath;
    staticCheckpoint = selectedStaticCheckpoint;
    staticCheckpointGeneratedForTopology = generateRegionStatic;
    shellClockFrequencyMHz = effectiveShellClockFrequency;
    staticCheckpointClockFrequencyMHz =
      if generateRegionStatic then effectiveShellClockFrequency else null;
    strict = checkedStrict;
    inherit shellCmakeFlags shellSynthesisCmakeFlags;
    synthesisAnalysis = {
      canonicalBuildDependency = false;
      policy = synthesisAnalysisPolicy;
      synthesis = residentShellSynthesis;
      raw = synthesisAnalysisRaw;
      stage = synthesisAnalysisStage;
      gate = synthesisAnalysisGate;
      metadata = "metadata/synthesis-analysis.json";
      classification = "metadata/classification";
    };
    timingOracle = {
      canonicalBuildDependency = false;
      policy = timingOraclePolicy;
      stage = timingOracleStage;
      gate = timingOracleGate;
      metadata = "metadata/timing-oracle.json";
      classification = "metadata/classification";
    };
    physical = {
      strict = checkedStrict;
      resources.cores = checkedImplementationCores;
      directives = implementationDirectives;
      inherit combineOptPlace;
      staticCheckpoint = {
        generatedForTopology = generateRegionStatic;
        source = selectedStaticCheckpoint;
        path = staticSynthesizedCheckpoint;
      };
      image = "self";
      incremental =
        if checkedIncrementalReference == null then
          null
        else
          {
            experimental = true;
            reference = checkedIncrementalReference;
            stages = {
              opt = incrementalOpt;
              place = incrementalPlace;
              route = incrementalRoute;
              validate = incrementalValidate;
              gate = incrementalGate;
            };
          };
      synthesizedCheckpoints = synthesizedCheckpoints;
      units = {
        config_0 = {
          inputs = dynamicInputs;
          link = dynamicLink;
          opt = dynamicOpt;
          place = dynamicPlace;
          route = dynamicRoute;
          validate = dynamicValidate;
          gate = dynamicValidationGate;
          finalize = dynamic;
        };
      }
      // lib.optionalAttrs (outerLink != null) {
        shell = {
          inputs = outerInputs;
          link = outerLink;
          opt = outerOpt;
          place = outerPlace;
          route = outerRoute;
          validate = outerValidate;
          gate = outerValidationGate;
        };
      };
    }
    // subdivisionProvenance;
  };
}
