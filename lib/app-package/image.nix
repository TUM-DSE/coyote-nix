# The final application image: bitgen of the application partials and the
# installed package.
scope:
let
  inherit (scope)
    anyProtectedStaticDifference
    appExpectedBitstreams
    appImplementationBaseFlags
    boardProfile
    checkRetainedRegions
    checkedImplementationCores
    checkedIncrementalReference
    checkedRebuildRegions
    checkedUserProjectDelta
    contract
    elaboration
    finalBitgenCommand
    implementationInputs
    importStageFiles
    incrementalGate
    incrementalOpt
    incrementalPlace
    incrementalRoute
    incrementalValidate
    installAppExport
    installValidationResult
    lib
    link
    linkSourceIntegrity
    malformedIntegrityEvidence
    mkStage
    opt
    place
    placeSourceIntegrity
    placementCandidates
    placementRecommendation
    pname
    requirePrVerify
    retainedRegionsEvidence
    route
    routeSourceIntegrity
    routed
    shellPackage
    stageNativeBuildInputs
    synth
    validate
    validationGate
    xilinxVersion
    ;
in
{
  final = mkStage {
    inherit pname xilinxVersion;
    board = boardProfile;
    cores = checkedImplementationCores;
    checkTimingLog = false;
    cmakeFlags = appImplementationBaseFlags ++ [ "-DSHELL_PATH=${implementationInputs}" ];
    preBuildSetup = ''
      test -e ${validationGate}/metadata/outcome
      ${importStageFiles {
        previousStage = validate;
        paths = [ "checkpoints/config_0/shell_routed_c0.dcp" ];
      }}
      mkdir -p "$build_dir/reports/config_0"
      # validate's reports include link's; copy writable so they can overlap.
      cp -r --no-preserve=mode ${link}/reports/config_0/. "$build_dir/reports/config_0/"
      cp -r --no-preserve=mode ${validate}/reports/config_0/. "$build_dir/reports/config_0/"
      ${lib.optionalString (checkedUserProjectDelta != null) ''
        expected_locked_sha256="$(jq -r '.compatibility.shellRoutedLockedDcpSha256' \
          ${shellPackage}/metadata/shell.json)"
        for descriptor in \
          'link|${link}|${linkSourceIntegrity.gatePath}' \
          'place|${place}|${placeSourceIntegrity.gatePath}' \
          'route|${route}|${routeSourceIntegrity.gatePath}'; do
          IFS='|' read -r phase stage gate_path <<< "$descriptor"
          gate="$stage/$gate_path"
          if [ ! -f "$gate" ]; then
            echo "ERROR: $phase stage lacks its protected-static integrity result" >&2
            exit 1
          fi
          if ! jq -e \
            --arg expected "$expected_locked_sha256" \
            --arg phase "$phase" \
            --argjson requirePrVerify ${lib.boolToString requirePrVerify} \
            '
              type == "object"
              and .schemaVersion == 1
              and .api == "coyote-nix.protected-static-integrity/v1"
              and .kind == "coyote-protected-static-integrity"
              and .failClosed == $requirePrVerify
              and (.outcome == "accepted" or (!$requirePrVerify and .outcome == "rejected"))
              and .phase == $phase
              and (.reference.checkpointSha256 | type == "string" and test("^[0-9a-f]{64}$"))
              and .reference.checkpointSha256 == $expected
              and (.candidate.checkpointSha256 | type == "string" and test("^[0-9a-f]{64}$"))
              and (.reasons | type == "array")
              and (.partitionPins.identical | type == "boolean")
              and (.protectedStatic.placement.identical | type == "boolean")
              and (.protectedStatic.routing.identical | type == "boolean")
              and (if .outcome == "accepted"
                then .reasons == []
                  and .partitionPins.identical
                  and .protectedStatic.placement.identical
                  and .protectedStatic.routing.identical
                else !$requirePrVerify and (.reasons | length > 0)
                  and ${anyProtectedStaticDifference}
                end)
            ' "$gate" >/dev/null; then
            echo "${malformedIntegrityEvidence}" >&2
            jq . "$gate" >&2 || true
            exit 1
          fi
          if [ "$(jq -r '.outcome' "$gate")" = rejected ]; then
            if ${if requirePrVerify then "true" else "false"}; then
              echo "ERROR: protected-static compatibility verification rejected $phase: $gate" >&2
              jq -r '.reasons[] | "  - " + .' "$gate" >&2
              exit 1
            fi
            echo "WARNING: protected-static compatibility verification rejected $phase: $gate" >&2
            jq -r '.reasons[] | "  - " + .' "$gate" >&2
          fi
          cp -a "$stage/reports/config_0/source-delta-$phase" \
            "$build_dir/reports/config_0/"
        done
      ''}
    '';
    buildCommands = [
      (finalBitgenCommand appExpectedBitstreams)
    ];
    expectedPaths =
      map (artifact: "bitstreams/${artifact}") appExpectedBitstreams
      ++ lib.optionals (checkedRebuildRegions != null) [ retainedRegionsEvidence ];
    nativeBuildInputs = stageNativeBuildInputs;
    extraInstallPhase = ''
      ${
        lib.optionalString (checkedRebuildRegions != null) (
          checkRetainedRegions "routed" "$build_dir/${retainedRegionsEvidence}"
        )
      }${installAppExport}
      ${installValidationResult validationGate}
    '';
    extraAttrs = {
      passthru.coyoteTwoStage = contract // {
        stages = {
          inherit
            elaboration
            synth
            routed
            link
            opt
            place
            route
            validate
            validationGate
            implementationInputs
            placementCandidates
            placementRecommendation
            ;
          incremental =
            if checkedIncrementalReference == null then
              null
            else
              {
                opt = incrementalOpt;
                place = incrementalPlace;
                route = incrementalRoute;
                validate = incrementalValidate;
                gate = incrementalGate;
              };
        };
      };
    };
    description = "Coyote ${boardProfile.platform} BUILD_APP partial artifacts";
  };
}
