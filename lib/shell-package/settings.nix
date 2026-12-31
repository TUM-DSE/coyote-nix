# The shell's CMake settings and implementation recipe: flags, regions,
# directives, topology, cores, incremental reference, PCIe generation and
# static clock.
scope:
let
  inherit (scope)
    boardProfile
    cmakeFlags
    coyoteRoot
    enShellPblock
    implementation
    lib
    selectedStaticPath
    synthesisAnalysisPolicy
    timingOraclePolicy
    ;
in
rec {
  shellBaseCmakeFlags = cmakeFlags ++ [
    "-DN_REGIONS:STRING=${checkedRegionFlag}"
    "-DFDEV_NAME:STRING=${boardProfile.platform}"
    "-DBUILD_APP:STRING=0"
    "-DBUILD_STATIC:STRING=0"
    "-DBUILD_SHELL:STRING=1"
    "-DEN_PR:STRING=1"
    "-DEN_SHELL_PBLOCK:STRING=${enShellPblock}"
  ];
  shellSynthesisCmakeFlags = shellBaseCmakeFlags ++ [
    # Synthesis and its fast analysis do not read the routed/fixed static DCP.
    # Avoid making this stage wait for an unrelated static realization.
    "-DSTATIC_PATH=${coyoteRoot}/hw/checkpoints"
    "-DSYNTHESIS_ANALYSIS_MAX_PATHS:STRING=${toString synthesisAnalysisPolicy.maxPaths}"
    "-DSYNTHESIS_ANALYSIS_MAX_FANOUT_NETS:STRING=${toString synthesisAnalysisPolicy.maxFanoutNets}"
  ];
  shellCmakeFlags = shellBaseCmakeFlags ++ [
    "-DSTATIC_PATH=${selectedStaticPath}"
    "-DTIMING_ORACLE_REJECT_RQA_BELOW:STRING=${toString timingOraclePolicy.rejectRqaBelow}"
    "-DTIMING_ORACLE_PASS_RQA_AT_LEAST:STRING=${toString timingOraclePolicy.passRqaAtLeast}"
    "-DTIMING_ORACLE_MAX_PATHS:STRING=${toString timingOraclePolicy.maxPaths}"
  ];

  regionIds = lib.range 0 (checkedImplementationTopology.regions - 1);
  shellExpectedBitstreams =
    lib.filter (
      artifact: !(lib.hasPrefix "config_0/vfpga_c0_" artifact)
    ) boardProfile.twoStage.shellExpectedBitstreams
    ++ map (
      region: "config_0/vfpga_c0_${toString region}.${boardProfile.twoStage.appPartialExtension}"
    ) regionIds;
  shellImplementationBaseFlags = shellCmakeFlags ++ [
    "-DIMMUTABLE_IMPLEMENTATION_STAGES:BOOL=ON"
  ];
  effectiveFlagValue =
    name: flags:
    let
      matches = builtins.filter (entry: entry != null) (
        map (flag: builtins.match "^-D${name}(:[^=]+)?=(.*)$" flag) flags
      );
    in
    if matches == [ ] then null else builtins.elemAt (lib.last matches) 1;
  flagIsTrue =
    value:
    builtins.elem value [
      "1"
      "ON"
      "TRUE"
      "YES"
    ];
  optimizedCompatibility = flagIsTrue (effectiveFlagValue "BUILD_OPT" cmakeFlags);
  defaultDirectives = {
    opt = "project";
    place = "project";
    physOpt = "project";
    route = "project";
    postRoutePhysOpt = "project";
    finalRoute = "project";
  };
  implementationDirectives = defaultDirectives // (implementation.directives or { });
  implementationTopology =
    implementation.topology or {
      configurations = 1;
      regions = 1;
    };
  checkedImplementationTopology =
    if
      !(builtins.isAttrs implementationTopology)
      ||
        builtins.attrNames implementationTopology != [
          "configurations"
          "regions"
        ]
      || !builtins.isInt implementationTopology.configurations
      || !builtins.isInt implementationTopology.regions
      || implementationTopology.configurations != 1
      || implementationTopology.regions < 1
      || implementationTopology.regions > 15
    then
      throw "coyote-nix: implementation.topology must request one configuration and 1..15 regions"
    else if boardProfile.board != "v80" && implementationTopology.regions != 1 then
      throw "coyote-nix: multi-region implementation topology is supported only on V80"
    else
      implementationTopology;
  regionFlag = effectiveFlagValue "N_REGIONS" cmakeFlags;
  checkedRegionFlag =
    if regionFlag != null && regionFlag != toString checkedImplementationTopology.regions then
      throw "coyote-nix: N_REGIONS CMake flag must match implementation.topology.regions"
    else
      toString checkedImplementationTopology.regions;
  configFlag = effectiveFlagValue "N_CONFIG" cmakeFlags;
  checkedConfigFlag =
    if configFlag != null && configFlag != "1" then
      throw "coyote-nix: N_CONFIG CMake flag must match the one-configuration topology"
    else
      "1";
  # Vivado 2025.1's router segfaults while building its netlist for V80
  # designs with a reconfigurable partition when it uses several threads
  # (route_design, Phase 1, rt::HARTNetlistBldrBase::buildNetlist). One
  # thread routes the same checkpoint cleanly, so routing on the V80 uses one.
  routeCores = phase: cores: if boardProfile.board == "v80" && phase == "route" then 1 else cores;
  implementationCores = implementation.resources.cores or 8;
  checkedImplementationCores =
    if builtins.isInt implementationCores && implementationCores > 0 then
      implementationCores
    else
      throw "coyote-nix: implementation.resources.cores must be a positive integer";
  incrementalReference = implementation.incrementalReference or null;
  checkedIncrementalReference =
    if incrementalReference == null then
      null
    else if boardProfile.board != "u280" then
      throw "coyote-nix: incremental implementation references support only U280"
    else if !lib.isDerivation incrementalReference then
      throw "coyote-nix: implementation.incrementalReference must be a derivation"
    else
      incrementalReference;
  effectivePcieGeneration = effectiveFlagValue "PCIE_GEN" cmakeFlags;
  # Mirror Coyote's V80 validation_checks_hw(): shell/app flows coerce an
  # omitted or 250 MHz SCLK_F to 333 MHz, while other explicit frequencies win.
  # The region-matched static checkpoint must use that exact shell clock.
  requestedStaticClockFrequency = effectiveFlagValue "SCLK_F" cmakeFlags;
  effectiveShellClockFrequency =
    if boardProfile.board != "v80" then
      null
    else if requestedStaticClockFrequency == null || requestedStaticClockFrequency == "250" then
      "333"
    else
      requestedStaticClockFrequency;
  implementationPcieGeneration =
    if effectivePcieGeneration == null then
      "4"
    else if
      builtins.elem effectivePcieGeneration [
        "4"
        "5"
      ]
    then
      effectivePcieGeneration
    else
      throw "coyote-nix: PCIE_GEN must be 4 or 5";
}
