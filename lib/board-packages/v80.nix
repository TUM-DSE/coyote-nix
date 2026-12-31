# The V80 packages: synthesis, routing, bitstreams and simulation.
scope:
let
  inherit (scope)
    copyPreviousStageSetup
    finalBitgenCommand
    installCheckpointReports
    installFinalReportsAndArtifacts
    lib
    mkCoyoteSimPackage
    pnamePrefix
    staticMkStage
    ;
in
{
  mkV80Packages =
    board:
    let
      xilinxVersion = board.xilinxVersion;
      includeStaticCheckpoint = board.staticBuild or false;
      # With several configurations, application reconfiguration is on. Versal
      # has no nested reconfiguration, so Coyote does not route a shell first
      # but places and routes every configuration in full (flow_dyn_versal),
      # and bitgen writes one partial image per configuration.
      configurations = board.configurations or 1;
      reconfigurable = configurations > 1;
      configIndices = lib.range 0 (configurations - 1);
      synthesisCheckpointDirs = [
        "shell"
        "config_0"
      ]
      ++ lib.optionals reconfigurable (map (i: "config_${toString i}") (lib.drop 1 configIndices))
      ++ lib.optionals includeStaticCheckpoint [ "static" ];
      userSynthCheckpoints = map (
        i: "checkpoints/config_${toString i}/user_synthed_c${toString i}_0.dcp"
      ) configIndices;
      partialImages = lib.optionals reconfigurable (
        map (i: "config_${toString i}/vfpga_c${toString i}_0.pdi") configIndices
      );
      finalArtifacts = board.finalArtifacts ++ partialImages;
      generatedSynth = staticMkStage {
        pname = board.synthPname or "${pnamePrefix}-${board.platform}-synth";
        inherit board xilinxVersion;
        cmakeFlags = board.cmakeFlags or [ ];
        buildCommands = [
          "make project"
          "make synth"
        ];
        expectedPaths = [
          "checkpoints/shell/shell_synthed.dcp"
        ]
        ++ (if reconfigurable then userSynthCheckpoints else lib.take 1 userSynthCheckpoints)
        ++ lib.optionals includeStaticCheckpoint [
          "checkpoints/static/static_synthed.dcp"
        ];
        extraInstallPhase = installCheckpointReports {
          checkpointDirs = synthesisCheckpointDirs;
          reportDirs = synthesisCheckpointDirs;
        };
        description = "Coyote ${board.platform} synthesis stage";
      };
      synth = board.synthesisPackage or generatedSynth;

      routed = staticMkStage {
        pname = board.routedPname or "${pnamePrefix}-${board.platform}-routed";
        inherit board xilinxVersion;
        cmakeFlags = (board.cmakeFlags or [ ]) ++ (board.routedCmakeFlags or [ ]);
        preBuildSetup = copyPreviousStageSetup synth {
          checkpointDirs = synthesisCheckpointDirs;
          reportDirs = synthesisCheckpointDirs;
          logDirs = synthesisCheckpointDirs;
        };
        # Without IMMUTABLE_IMPLEMENTATION_STAGES, Coyote's app target runs
        # the dynamic flow when BUILD_APP is off.
        buildCommands = [
          "make project"
          (if reconfigurable then "make app" else "make shell")
        ];
        expectedPaths = [
          "checkpoints/shell/shell_synthed.dcp"
        ]
        ++ (if reconfigurable then userSynthCheckpoints else lib.take 1 userSynthCheckpoints)
        ++ lib.optionals includeStaticCheckpoint [
          "checkpoints/static/static_synthed.dcp"
        ]
        ++ [
          "checkpoints/shell_linked.dcp"
          "checkpoints/shell_opted.dcp"
          "checkpoints/shell_placed.dcp"
          "checkpoints/shell_phys_opted.dcp"
          "checkpoints/shell_routed.dcp"
        ]
        ++ lib.optionals reconfigurable (
          map (i: "checkpoints/config_${toString i}/shell_routed_c${toString i}.dcp") configIndices
          ++ [ "checkpoints/dynamic_route_complete" ]
        );
        extraInstallPhase = installCheckpointReports {
          copyAllCheckpoints = true;
          copyAllReports = true;
        };
        description = "Coyote ${board.platform} routed checkpoint stage";
      };

      final = staticMkStage {
        pname = board.finalPname or "${pnamePrefix}-${board.platform}";
        inherit board xilinxVersion;
        cmakeFlags = board.cmakeFlags or [ ];
        preBuildSetup = copyPreviousStageSetup routed { };
        buildCommands = [
          (finalBitgenCommand finalArtifacts)
        ];
        expectedPaths = map (artifact: "bitstreams/${artifact}") finalArtifacts;
        extraInstallPhase =
          lib.concatMapStrings (image: ''
            mkdir -p "$out/bitstreams/${dirOf image}"
          '') partialImages
          + installFinalReportsAndArtifacts finalArtifacts;
        description = "Coyote hardware build for ${board.platform}";
      };

      simPackages = lib.optionalAttrs (board ? simXilinxVersion && board.simXilinxVersion != null) {
        "${board.simPname or "${pnamePrefix}-${board.platform}-sim"}" = mkCoyoteSimPackage {
          pname = board.simPname or "${pnamePrefix}-${board.platform}-sim";
          inherit board;
          xilinxVersion = board.simXilinxVersion;
          cmakeFlags = board.simCmakeFlags or [ ];
          stageBuilder = staticMkStage;
        };
      };
    in
    {
      "${board.synthPname or "${pnamePrefix}-${board.platform}-synth"}" = synth;
      "${board.routedPname or "${pnamePrefix}-${board.platform}-routed"}" = routed;
      "${board.finalPname or "${pnamePrefix}-${board.platform}"}" = final;
    }
    // simPackages;
}
