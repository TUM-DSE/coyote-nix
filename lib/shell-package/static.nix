# The static checkpoint the shell links against: Coyote's, the caller's, or
# one synthesized for a V80 region count.
scope:
let
  inherit (scope)
    boardProfile
    checkedConfigFlag
    checkedImplementationTopology
    checkedRegionFlag
    checkedSubdivisionReference
    cmakeFlags
    coyoteRoot
    effectiveShellClockFrequency
    implementationPcieGeneration
    installCheckpointReports
    lib
    mkStage
    pname
    regionIds
    staticPath
    xilinxVersion
    ;
in
rec {
  defaultStaticPath = "${coyoteRoot}/hw/checkpoints";
  effectiveStaticPath = if staticPath == null then defaultStaticPath else toString staticPath;
  generateRegionStatic =
    boardProfile.board == "v80" && checkedImplementationTopology.regions > 1 && staticPath == null;
  staticFlowFlagNames = [
    "BUILD_APP"
    "BUILD_STATIC"
    "BUILD_SHELL"
    "EN_PR"
    "EN_SHELL_PBLOCK"
    "FDEV_NAME"
    "IMMUTABLE_IMPLEMENTATION_STAGES"
    "N_CONFIG"
    "N_REGIONS"
    "PCIE_GEN"
    "SCLK_F"
    "STATIC_PATH"
  ];
  isNamedCmakeFlag = name: flag: lib.hasPrefix "-D${name}=" flag || lib.hasPrefix "-D${name}:" flag;
  staticSynthesisCmakeFlags =
    builtins.filter (
      flag: !(builtins.any (name: isNamedCmakeFlag name flag) staticFlowFlagNames)
    ) cmakeFlags
    ++ [
      "-DFDEV_NAME:STRING=${boardProfile.platform}"
      "-DN_CONFIG:STRING=${checkedConfigFlag}"
      "-DN_REGIONS:STRING=${checkedRegionFlag}"
      "-DPCIE_GEN:STRING=${implementationPcieGeneration}"
      "-DSCLK_F:STRING=${effectiveShellClockFrequency}"
      "-DBUILD_APP:STRING=0"
      "-DBUILD_STATIC:STRING=1"
      "-DBUILD_SHELL:STRING=0"
      "-DEN_PR:STRING=0"
      "-DEN_SHELL_PBLOCK:STRING=0"
      "-DSTATIC_PATH=${defaultStaticPath}"
    ];
  regionStaticSynthesis =
    if !generateRegionStatic then
      null
    else
      mkStage {
        pname = "${pname}-region-static-synth";
        board = boardProfile;
        inherit xilinxVersion;
        cmakeFlags = staticSynthesisCmakeFlags;
        buildCommands = [
          "make project"
          "make synth"
        ];
        expectedPaths = [
          "checkpoints/static/static_synthed.dcp"
          "checkpoints/shell/shell_synthed.dcp"
        ]
        ++ map (region: "checkpoints/config_0/user_synthed_c0_${toString region}.dcp") regionIds;
        extraInstallPhase = ''
          ${installCheckpointReports {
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
          }}
          install -D -m0644 \
            "$out/checkpoints/static/static_synthed.dcp" \
            "$out/checkpoints/static_synthed_v80_gen${implementationPcieGeneration}.dcp"
        '';
        description = lib.concatStrings [
          "Coyote V80 ${toString checkedImplementationTopology.regions}-region"
          " static synthesis checkpoint"
        ];
      };
  effectiveStaticRoutedCheckpoint = lib.concatStrings [
    "${effectiveStaticPath}"
    "/static_routed_locked_${boardProfile.platform}.dcp"
  ];
  subdivisionCheckpoint = lib.escapeShellArg "${checkedSubdivisionReference.checkpoint}";
  missingOracleArtifact = lib.concatStrings [
    "ERROR: timing oracle summary declares placement but artifact is missing:"
    " $artifact"
  ];
  selectedStaticPath =
    if generateRegionStatic then "${regionStaticSynthesis}/checkpoints" else effectiveStaticPath;
  selectedStaticCheckpoint =
    if boardProfile.fpgaArchitecture == "versal" then
      "${selectedStaticPath}/static_synthed_${boardProfile.platform}"
      + "_gen${implementationPcieGeneration}.dcp"
    else
      "${selectedStaticPath}/static_routed_locked_${boardProfile.platform}.dcp";
}
