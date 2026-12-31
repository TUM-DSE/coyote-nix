# The U280 packages: static (built or imported), synthesis, routing, bitstreams
# and simulation.
scope:
let
  inherit (scope)
    checkedUserProjectDelta
    copyPreviousStageSetup
    coyoteRoot
    finalBitgenCommand
    installCheckpointReports
    installFinalReportsAndArtifacts
    lib
    mkAppElaborationStage
    mkCoyoteSimPackage
    mkProtectedStaticIntegrityGate
    mkStage
    mkStaticExport
    mkStaticImport
    pnamePrefix
    staticMkStage
    ;
in
{
  mkU280Packages =
    board:
    let
      xilinxVersion = board.xilinxVersion;
      legacyStaticCheckpointDirectory = board.staticCheckpointDirectory or null;
      requestedStaticCheckpoint = board.staticCheckpoint or null;
      requestedStage = requestedStaticCheckpoint.stage;
      buildCoyoteSourceId = builtins.hashString "sha256" (toString coyoteRoot);
      importedStaticCheckpoint =
        if legacyStaticCheckpointDirectory != null then
          throw (
            lib.concatStrings [
              "coyote-nix: staticCheckpointDirectory is not a fail-closed interface;"
              " use staticCheckpoint with a validated-stage contract"
            ]
          )
        else if requestedStaticCheckpoint == null then
          null
        else if !builtins.isAttrs requestedStaticCheckpoint then
          throw "coyote-nix: U280 staticCheckpoint must be an attribute set"
        else if
          builtins.attrNames (removeAttrs requestedStaticCheckpoint [ "manifestId" ]) != [
            "checkpointSha256"
            "coyoteSourceId"
            "fixedRouteNets"
            "stage"
          ]
        then
          throw (
            lib.concatStrings [
              "coyote-nix: U280 staticCheckpoint requires exactly stage, checkpointSha256,"
              " coyoteSourceId, and fixedRouteNets"
            ]
          )
        else if !(builtins.isPath requestedStage || lib.isDerivation requestedStage) then
          throw (
            lib.concatStrings [
              "coyote-nix: U280 staticCheckpoint.stage must be an immutable Nix path"
              " or derivation"
            ]
          )
        else if
          !builtins.isString requestedStaticCheckpoint.checkpointSha256
          || builtins.match "[0-9a-f]{64}" requestedStaticCheckpoint.checkpointSha256 == null
        then
          throw (
            lib.concatStrings [
              "coyote-nix: U280 staticCheckpoint.checkpointSha256 must be"
              " a lowercase SHA-256 digest"
            ]
          )
        else if
          !builtins.isString requestedStaticCheckpoint.coyoteSourceId
          || builtins.match "[0-9a-f]{64}" requestedStaticCheckpoint.coyoteSourceId == null
        then
          throw (
            lib.concatStrings [
              "coyote-nix: U280 staticCheckpoint.coyoteSourceId must be"
              " a lowercase SHA-256 digest"
            ]
          )
        else if requestedStaticCheckpoint.coyoteSourceId != buildCoyoteSourceId then
          throw "coyote-nix: U280 staticCheckpoint Coyote source does not match this build"
        else if
          !builtins.isInt requestedStaticCheckpoint.fixedRouteNets
          || requestedStaticCheckpoint.fixedRouteNets < 1
        then
          throw "coyote-nix: U280 staticCheckpoint.fixedRouteNets must be a positive integer"
        else
          lib.warnIf (requestedStaticCheckpoint ? manifestId)
            "coyote-nix: U280 staticCheckpoint.manifestId is no longer used and is ignored"
            (removeAttrs requestedStaticCheckpoint [ "manifestId" ]);
      skipIntermediateRouteCheckpoints = board.skipIntermediateRouteCheckpoints or false;
      intermediateRouteCheckpoints = lib.optionals (!skipIntermediateRouteCheckpoints) [
        "checkpoints/shell_opted.dcp"
        "checkpoints/shell_placed.dcp"
        "checkpoints/shell_phys_opted.dcp"
      ];
      staticSynth =
        if importedStaticCheckpoint != null then
          null
        else
          staticMkStage {
            pname = board.staticSynthPname or "${pnamePrefix}-${board.platform}-static-synth";
            inherit board xilinxVersion;
            cmakeFlags = [
              "-DBUILD_APP:STRING=0"
              "-DBUILD_STATIC:STRING=1"
              "-DBUILD_SHELL:STRING=0"
            ]
            ++ (board.staticCmakeFlags or [ ]);
            buildCommands = [
              "make project"
              "make synth"
            ];
            expectedPaths = [
              "checkpoints/static/static_synthed.dcp"
              "checkpoints/shell/shell_synthed.dcp"
              "checkpoints/config_0/user_synthed_c0_0.dcp"
            ];
            extraInstallPhase = installCheckpointReports {
              checkpointDirs = [
                "static"
                "shell"
                "config_0"
              ];
              reportDirs = [
                "static"
                "shell"
                "config_0"
              ];
            };
            description = "Coyote ${board.platform} static synthesis stage";
          };

      staticRouted =
        if staticSynth == null then
          null
        else
          staticMkStage {
            pname = board.staticRoutedPname or "${pnamePrefix}-${board.platform}-static-routed";
            inherit board xilinxVersion;
            cmakeFlags = [
              "-DBUILD_APP:STRING=0"
              "-DBUILD_STATIC:STRING=1"
              "-DBUILD_SHELL:STRING=0"
            ]
            ++ (board.staticCmakeFlags or [ ]);
            preBuildSetup = copyPreviousStageSetup staticSynth {
              checkpointDirs = [
                "static"
                "shell"
                "config_0"
              ];
              reportDirs = [
                "static"
                "shell"
                "config_0"
              ];
            };
            buildCommands = [
              "make project"
              "make shell"
            ];
            expectedPaths = [
              "checkpoints/static/static_synthed.dcp"
              "checkpoints/shell/shell_synthed.dcp"
              "checkpoints/config_0/user_synthed_c0_0.dcp"
              "checkpoints/shell_linked.dcp"
            ]
            ++ intermediateRouteCheckpoints
            ++ [
              "checkpoints/shell_routed.dcp"
              "checkpoints/static_routed_locked.dcp"
            ];
            extraInstallPhase = installCheckpointReports {
              copyAllCheckpoints = true;
              copyAllReports = true;
            };
            description = "Coyote ${board.platform} static routed checkpoint stage";
          };

      static =
        if importedStaticCheckpoint != null then
          mkStaticImport {
            pname = board.staticPname or "${pnamePrefix}-${board.platform}-static";
            inherit board;
            contract = importedStaticCheckpoint;
          }
        else
          mkStaticExport {
            pname = board.staticPname or "${pnamePrefix}-${board.platform}-static";
            inherit board;
            routedStage = staticRouted;
          };

      mkImportedStaticIntegrity =
        phase: candidateCheckpoint:
        if checkedUserProjectDelta == null then
          null
        else
          mkProtectedStaticIntegrityGate {
            inherit phase board;
            referenceCheckpoint = "${static}/checkpoints/static_routed_locked_u280.dcp";
            inherit candidateCheckpoint;
            referenceContract = "${static}/metadata/static-checkpoint.json";
            referenceContractId = importedStaticCheckpoint.checkpointSha256;
            expectedReferenceCheckpointSha256 = importedStaticCheckpoint.checkpointSha256;
            partitionPaths = [ "inst_shell" ];
            reportDirectory = "reports/source-delta-${phase}";
          };
      linkIntegrity = mkImportedStaticIntegrity "link" "checkpoints/shell_linked.dcp";
      placeIntegrity = mkImportedStaticIntegrity "place" "checkpoints/shell_phys_opted.dcp";
      routeIntegrity = mkImportedStaticIntegrity "route" "checkpoints/shell_routed.dcp";
      importedStaticIntegrityGates = lib.optionals (checkedUserProjectDelta != null) [
        linkIntegrity
        placeIntegrity
        routeIntegrity
      ];

      synthesisCmakeFlags = [
        "-DBUILD_APP:STRING=0"
        "-DBUILD_STATIC:STRING=0"
        "-DBUILD_SHELL:STRING=1"
      ]
      ++ (board.appCmakeFlags or [ ]);

      elaboration = mkAppElaborationStage {
        pname = board.elaborationPname or "${pnamePrefix}-${board.platform}-elaboration";
        inherit board xilinxVersion;
        cmakeFlags = synthesisCmakeFlags;
        buildApp = false;
        buildShell = true;
      };

      synth = mkStage {
        pname = board.synthPname or "${pnamePrefix}-${board.platform}-synth";
        inherit board xilinxVersion;
        cmakeFlags = synthesisCmakeFlags;
        preBuildSetup = ''
          test -f ${elaboration}/reports/app-elaboration/complete
          test "$(cat ${elaboration}/reports/app-elaboration/complete)" = \
            'coyote-nix.app-elaboration/v1'
          jq -e \
            --arg board '${board.board}' \
            --arg part '${board.fpgaPart}' \
            '.api == "coyote-nix.app-elaboration/v1"
             and .board == $board
             and .fpgaPart == $part
             and .flow.buildApp == false
             and .flow.buildShell == true
             and .flow.rtlOnly == true
             and .flow.synthesis == false
             and .flow.implementation == false
             ${
               lib.optionalString (checkedUserProjectDelta != null) ''
                 and .baseCoyoteSourceId == "${checkedUserProjectDelta.base.sourceId}"
                 and .coyoteSourceId == "${checkedUserProjectDelta.effectiveSourceId}"
                 and .coyoteSourceDeltaId == "${checkedUserProjectDelta.contractId}"
               ''
             }' \
            ${elaboration}/metadata/elaboration.json >/dev/null
        '';
        buildCommands = [
          "make project"
          "make synth"
        ];
        expectedPaths = [
          "checkpoints/shell/shell_synthed.dcp"
          "checkpoints/config_0/user_synthed_c0_0.dcp"
        ];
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
        description = "Coyote ${board.platform} shell synthesis stage";
      };

      routed = mkStage {
        pname = board.routedPname or "${pnamePrefix}-${board.platform}-routed";
        inherit board xilinxVersion;
        cmakeFlags = [
          "-DBUILD_APP:STRING=0"
          "-DBUILD_STATIC:STRING=0"
          "-DBUILD_SHELL:STRING=1"
          "-DSTATIC_PATH=${static}/checkpoints"
        ]
        ++ (board.appCmakeFlags or [ ]);
        preBuildSetup = copyPreviousStageSetup synth {
          checkpointDirs = [
            "shell"
            "config_0"
          ];
          reportDirs = [
            "shell"
            "config_0"
          ];
        };
        buildCommands = [
          "make project"
          "make shell"
        ]
        ++ map (integrity: integrity.command) importedStaticIntegrityGates;
        expectedPaths = [
          "checkpoints/shell/shell_synthed.dcp"
          "checkpoints/config_0/user_synthed_c0_0.dcp"
          "checkpoints/shell_linked.dcp"
        ]
        ++ intermediateRouteCheckpoints
        ++ [
          "checkpoints/shell_routed.dcp"
        ]
        ++ lib.concatMap (integrity: integrity.expectedPaths) importedStaticIntegrityGates;
        extraInstallPhase = installCheckpointReports {
          copyAllCheckpoints = true;
          copyAllReports = true;
        };
        description = "Coyote ${board.platform} routed checkpoint stage";
      };

      final = mkStage {
        pname = board.finalPname or "${pnamePrefix}-${board.platform}";
        inherit board xilinxVersion;
        cmakeFlags = [
          "-DBUILD_APP:STRING=0"
          "-DBUILD_STATIC:STRING=0"
          "-DBUILD_SHELL:STRING=1"
          "-DSTATIC_PATH=${static}/checkpoints"
        ]
        ++ (board.appCmakeFlags or [ ]);
        preBuildSetup =
          copyPreviousStageSetup routed { }
          + lib.optionalString (checkedUserProjectDelta != null) ''
            for phase in link place route; do
              gate=${routed}/reports/source-delta-$phase/gate.json
              if [ ! -f "$gate" ]; then
                echo "ERROR: routed stage lacks $phase protected-static integrity evidence" >&2
                exit 1
              fi
              jq -e \
                --arg phase "$phase" \
                --arg deltaContractId '${checkedUserProjectDelta.contractId}' \
                --arg referenceSha256 '${importedStaticCheckpoint.checkpointSha256}' \
                '.schemaVersion == 1
                 and .api == "coyote-nix.protected-static-integrity/v1"
                 and .failClosed == true
                 and .outcome == "accepted"
                 and .phase == $phase
                 and .reference.baseCoyoteSourceId == "${checkedUserProjectDelta.base.sourceId}"
                 and .candidate.candidateCoyoteSourceId ==
                   "${checkedUserProjectDelta.candidate.sourceId}"
                 and .candidate.effectiveCoyoteSourceId ==
                   "${checkedUserProjectDelta.effectiveSourceId}"
                 and .candidate.sourceDeltaContractId == $deltaContractId
                 and .reference.checkpointSha256 == $referenceSha256
                 and .partitionPins.identical == true
                 and .protectedStatic.placement.identical == true
                 and .protectedStatic.routing.identical == true
                 and .reasons == []' "$gate" >/dev/null
            done
          ''
          + lib.optionalString (board ? finalEnablePr) ''
            base_tcl="$build_dir/base.tcl"
            expected_en_pr="${if board.finalEnablePr then "1" else "0"}"
            if ! grep -Eq '^set cfg\(en_pr\)[[:space:]]+[01]$' "$base_tcl"; then
              echo "ERROR: generated base.tcl has no canonical cfg(en_pr) assignment" >&2
              exit 1
            fi
            en_pr_line="set cfg(en_pr)                  $expected_en_pr"
            sed -E -i "s|^set cfg\(en_pr\)[[:space:]]+[01]$|$en_pr_line|" "$base_tcl"
            grep -Eq "^set cfg\(en_pr\)[[:space:]]+$expected_en_pr$" "$base_tcl"
          '';
        buildCommands = [
          (finalBitgenCommand board.finalArtifacts)
        ];
        expectedPaths = map (artifact: "bitstreams/${artifact}") board.finalArtifacts;
        extraInstallPhase = installFinalReportsAndArtifacts board.finalArtifacts;
        description = "Coyote hardware build for ${board.platform}";
      };

      simPackages = lib.optionalAttrs (board ? simXilinxVersion && board.simXilinxVersion != null) {
        "${board.simPname or "${pnamePrefix}-${board.platform}-sim"}" = mkCoyoteSimPackage {
          pname = board.simPname or "${pnamePrefix}-${board.platform}-sim";
          inherit board;
          xilinxVersion = board.simXilinxVersion;
          cmakeFlags = board.simCmakeFlags or [ ];
        };
      };
    in
    {
      "${board.elaborationPname or "${pnamePrefix}-${board.platform}-elaboration"}" = elaboration;
      "${board.synthPname or "${pnamePrefix}-${board.platform}-synth"}" = synth;
      "${board.routedPname or "${pnamePrefix}-${board.platform}-routed"}" = routed;
      "${board.staticPname or "${pnamePrefix}-${board.platform}-static"}" = static;
      "${board.finalPname or "${pnamePrefix}-${board.platform}"}" = final;
    }
    // simPackages;
}
