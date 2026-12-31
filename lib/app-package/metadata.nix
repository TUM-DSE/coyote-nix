# Application metadata, the source-delta provenance, the installed export
# and the passthru description.
scope:
let
  inherit (scope)
    appCmakeFlags
    appElaborationEnabled
    appExpectedBitstreams
    appSynthesizedCheckpoints
    artifactManifestSha256
    boardName
    boardProfile
    checkedImplementationCores
    checkedImplementationEnforceTiming
    checkedImplementationTopology
    checkedIncrementalReference
    checkedPlacementPortfolio
    checkedRebuildRegions
    checkedShellContract
    checkedStrict
    checkedUserProjectDelta
    checkedWriteFullImage
    combineOptPlace
    coyoteRoot
    effectiveUserProjectCoyoteRoot
    elaboration
    hwSource
    implementationDirectives
    implementationInputs
    implementedRegions
    incrementalGate
    incrementalOpt
    incrementalPlace
    incrementalRoute
    incrementalValidate
    initialConfigurationReference
    jqRaw
    lib
    link
    linkSourceIntegrity
    opt
    outShellMetadata
    pkgs
    place
    placeSourceIntegrity
    placementCandidates
    placementRecommendation
    pname
    provenance
    retainedRegions
    retainedRegionsEvidence
    retainedRegionsLinkEvidence
    route
    routeCandidateIds
    routeSourceIntegrity
    sha256Of
    shellPackage
    sourceDeltaReferenceContractId
    validate
    validationGate
    version
    writeArtifactManifest
    xilinxVersion
    ;
in
rec {
  sourceDeltaProvenance = lib.optionalAttrs (checkedUserProjectDelta != null) {
    effectiveUserProjectCoyoteSource = toString effectiveUserProjectCoyoteRoot;
    coyoteSourceDelta = {
      api = "coyote-nix.coyote-source-delta/v1";
      failClosed = true;
      policy = checkedUserProjectDelta.policy;
      contractId = checkedUserProjectDelta.contractId;
      baseSourceId = checkedUserProjectDelta.base.sourceId;
      baseRevision = checkedUserProjectDelta.base.revision;
      candidateSourceId = checkedUserProjectDelta.candidate.sourceId;
      candidateRevision = checkedUserProjectDelta.candidate.revision;
      effectiveSourceId = checkedUserProjectDelta.effectiveSourceId;
    };
  };
  sourceDeltaContract = lib.optionalAttrs (checkedUserProjectDelta != null) (
    sourceDeltaProvenance
    // {
      coyoteSourceDelta = sourceDeltaProvenance.coyoteSourceDelta // {
        proof = checkedUserProjectDelta.proof;
      };
    }
  );

  appMetadataBase = pkgs.writeText "${pname}-app-metadata-base.json" (
    builtins.toJSON {
      schemaVersion = 1;
      api = "coyote-nix.two-stage/v1";
      kind = "coyote-app";
      inherit version xilinxVersion;
      board = boardProfile.board;
      topology = checkedImplementationTopology;
      platform = boardProfile.platform;
      coyotePlatform = boardProfile.coyotePlatform;
      fpgaArchitecture = boardProfile.fpgaArchitecture;
      fpgaPart = boardProfile.fpgaPart;
      flow = {
        buildStatic = false;
        buildShell = false;
        buildApp = true;
        enPr = true;
        enShellPblock = boardProfile.twoStage.enShellPblock;
        stages = lib.optionals appElaborationEnabled [ "elaboration" ] ++ [
          "synth"
          "app-route"
          "bitgen"
        ];
      }
      // lib.optionalAttrs (checkedRebuildRegions != null || checkedWriteFullImage) {
        inherit implementedRegions retainedRegions;
        writeFullImage = checkedWriteFullImage;
      };
      shell = {
        package = toString shellPackage;
        metadata = "metadata/shell.json";
      };
      provenance = {
        coyoteSource = toString coyoteRoot;
        hardwareSource = toString hwSource;
        shellCoyoteSource = checkedShellContract.coyoteSource;
        coyoteSourceMatchesShell = toString coyoteRoot == checkedShellContract.coyoteSource;
        caller = provenance;
      }
      // sourceDeltaProvenance;
    }
  );

  installAppExport = ''
    mkdir -p "$out/checkpoints" "$out/reports" "$out/bitstreams" "$out/metadata"

    cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
    if [ -d "$build_dir/reports" ]; then
      cp -r "$build_dir/reports/." "$out/reports/"
    fi

    found_config=0
    for config_dir in "$build_dir"/bitstreams/config_*; do
      if [ -d "$config_dir" ]; then
        cp -r "$config_dir" "$out/bitstreams/"
        found_config=1
      fi
    done
    if [ "$found_config" -ne 1 ]; then
      echo "ERROR: BUILD_APP did not produce any config_* partial-artifact directory" >&2
      exit 1
    fi
    if find "$out/bitstreams" -mindepth 1 -maxdepth 1 ! -name 'config_*' | grep -q .; then
      echo "ERROR: app package contains a non-app bitstream artifact" >&2
      exit 1
    fi

    cp ${implementationInputs}/metadata/shell.json "$out/metadata/shell.json"
    cp ${implementationInputs}/metadata/compatibility-id "$out/metadata/shell-compatibility-id"
    cp ${implementationInputs}/metadata/initial-configuration-reference.json \
      "$out/metadata/initial-configuration-reference.json"

    ${writeArtifactManifest {
      roots = [
        "$out/checkpoints"
        "$out/reports"
        "$out/bitstreams"
      ];
      output = "$out/metadata/artifacts.json";
    }}

    shell_compatibility_id="$(tr -d '\n' < "$out/metadata/shell-compatibility-id")"
    shell_export_sha256="$(jq -r '.compatibility.exportCmakeSha256' "$out/metadata/shell.json")"
    shell_locked_dcp_sha256=${jqRaw ".compatibility.shellRoutedLockedDcpSha256" outShellMetadata}
    initial_configuration_reference_sha256=${sha256Of initialConfigurationReference}
    artifact_manifest_sha256=${artifactManifestSha256}
    application_id="$(
      printf '%s\0' \
        'coyote-nix-app-v1' \
        "$shell_compatibility_id" \
        "$artifact_manifest_sha256" \
        "$initial_configuration_reference_sha256" \
        | sha256sum | cut -d ' ' -f 1
    )"

    jq \
      --arg applicationId "$application_id" \
      --arg artifactManifestSha256 "$artifact_manifest_sha256" \
      --arg shellCompatibilityId "$shell_compatibility_id" \
      --arg shellExportCmakeSha256 "$shell_export_sha256" \
      --arg shellRoutedLockedDcpSha256 "$shell_locked_dcp_sha256" \
      --arg initialConfigurationReferenceSha256 "$initial_configuration_reference_sha256" \
      --slurpfile artifacts "$out/metadata/artifacts.json" \
      --slurpfile initialConfigurationReference ${initialConfigurationReference} \
      '.application = {
        id: $applicationId,
        artifactManifestSha256: $artifactManifestSha256,
        initialConfigurationReferenceSha256: $initialConfigurationReferenceSha256
      }
      | .shell += {
        compatibilityId: $shellCompatibilityId,
        exportCmakeSha256: $shellExportCmakeSha256,
        shellRoutedLockedDcpSha256: $shellRoutedLockedDcpSha256,
        initialConfigurationReference: $initialConfigurationReference[0]
      }
      | .artifacts = $artifacts[0]' \
      ${appMetadataBase} > "$out/metadata/app.json"
    printf '%s\n' "$application_id" > "$out/metadata/application-id"
  '';

  contract = {
    schemaVersion = 1;
    api = "coyote-nix.two-stage/v1";
    kind = "app";
    inherit version xilinxVersion;
    board = boardProfile.board;
    platform = boardProfile.platform;
    coyotePlatform = boardProfile.coyotePlatform;
    fpgaArchitecture = boardProfile.fpgaArchitecture;
    fpgaPart = boardProfile.fpgaPart;
    coyoteSource = toString coyoteRoot;
    hardwareSource = toString hwSource;
    shellPath = toString shellPackage;
    expectedBitstreams = appExpectedBitstreams;
    topology = checkedImplementationTopology;
    regions = {
      implemented = implementedRegions;
      retained = retainedRegions;
      retainedFromShell = retainedRegions != [ ];
      evidence = lib.optionalAttrs (checkedRebuildRegions != null) {
        api = "coyote.app-retained-regions/v1";
        link = retainedRegionsLinkEvidence;
        routed = retainedRegionsEvidence;
        failClosed = true;
      };
      writeFullImage = checkedWriteFullImage;
    };
    metadataPath = "metadata/app.json";
    shellMetadataPath = "metadata/shell.json";
    inherit appCmakeFlags shellPackage;
    stageNames = lib.optionals appElaborationEnabled [ "elaboration" ] ++ [
      "synth"
      "app-route"
      "bitgen"
    ];
    elaboration = {
      api = "coyote-nix.app-elaboration/v1";
      enabled = appElaborationEnabled;
      canonicalBuildDependency = appElaborationEnabled;
      stage = elaboration;
    };
    validationPath = "metadata/validation.json";
    strict = checkedStrict;
    implementation = {
      enforceTiming = checkedImplementationEnforceTiming;
      timingPolicy = if checkedImplementationEnforceTiming then "enforce" else "warn";
    };
    physical = {
      strict = checkedStrict;
      initialConfigurationReference = {
        api = "coyote-nix.initial-configuration-reference/v1";
        required = boardName == "v80";
        checkpoint =
          if boardName == "v80" then
            # the routed shell the V80 application starts from
            "checkpoints/config_0/shell_routed_c0.dcp"
          else
            null;
        metadata = "metadata/initial-configuration-reference.json";
        failClosed = true;
      };
      linkIntegrity =
        if checkedUserProjectDelta == null then
          {
            api = "coyote-nix.app-link-integrity/v1";
            partitionPinManifest = "reports/config_0/app_link_partition_pins_c0.json";
            summary = "reports/config_0/app_link_integrity_c0.json";
            failClosed = true;
          }
        else
          {
            api = "coyote-nix.protected-static-integrity/v1";
            failClosed = true;
            referenceContractId = sourceDeltaReferenceContractId;
            partitionPaths = [ "inst_shell/inst_dynamic/inst_user_wrapper_0" ];
            gates = {
              link = linkSourceIntegrity.gatePath;
              place = placeSourceIntegrity.gatePath;
              route = routeSourceIntegrity.gatePath;
            };
          };
      resources.cores = checkedImplementationCores;
      directives = implementationDirectives;
      inherit combineOptPlace;
      stages = {
        synthesizedCheckpoints = appSynthesizedCheckpoints;
        inputs = implementationInputs;
        inherit
          link
          opt
          place
          route
          validate
          ;
        gate = validationGate;
        image = "self";
      };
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
      placementPortfolio =
        if checkedPlacementPortfolio == null then
          null
        else
          {
            api = "coyote-nix.placement-portfolio/v1";
            maximumCandidates = 3;
            maximumRouteCandidates = 2;
            explicitRouteSelection = true;
            routeCandidates = routeCandidateIds;
            recommendation = placementRecommendation;
            candidates = lib.mapAttrs (_: candidate: {
              inherit (candidate)
                definition
                place
                diagnosis
                route
                validate
                gate
                ;
            }) placementCandidates;
          };
    };
  }
  // sourceDeltaContract;
}
