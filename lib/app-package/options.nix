# Checked arguments: elaboration, the source delta, strictness, the timing
# policy, CMake flags, directives, topology, cores and incremental
# reference.
scope:
let
  inherit (scope)
    boardName
    boardProfile
    checkedParentTopology
    checkedShellContract
    checkedWriteFullImage
    cmakeFlags
    coyoteRoot
    enableElaboration
    implementation
    implementedRegions
    isRegionSelectionFlag
    lib
    pkgs
    regionSelectionFlags
    shellPackage
    strict
    userProjectCoyoteSource
    xilinxVersion
    ;
in
rec {
  combineOptPlace = boardName == "u280" && xilinxVersion == "2023.2";
  collectPhysicalQorAssessment = !combineOptPlace;
  appElaborationEnabled = boardName == "u280" || enableElaboration;
  synthesizeBlockDesigns = boardName == "v80";
  checkedBaseCoyoteRoot =
    if checkedShellContract.coyoteSource == toString coyoteRoot then
      coyoteRoot
    else
      throw (
        lib.concatStrings [
          "coyote-nix: application coyoteRoot must equal the shell's exact Coyote source;"
          " use a verified U280 userProjectCoyoteSource delta for a user-project-only repair"
        ]
      );
  requestedUserProjectDelta =
    if userProjectCoyoteSource == null then
      null
    else
      import ../validateCoyoteSourceDelta.nix {
        inherit pkgs;
        baseSource = checkedBaseCoyoteRoot;
        sourceDelta = userProjectCoyoteSource;
      };
  checkedUserProjectDelta =
    if requestedUserProjectDelta == null then
      null
    else if boardName != "u280" then
      throw "coyote-nix: a split user-project Coyote source is supported only for U280 applications"
    else
      requestedUserProjectDelta;
  effectiveUserProjectCoyoteRoot = lib.defaultTo checkedBaseCoyoteRoot (
    lib.mapNullable (delta: delta.source) checkedUserProjectDelta
  );

  enShellPblock = if boardProfile.twoStage.enShellPblock then "1" else "0";
  checkedCallerFlags =
    if builtins.any isRegionSelectionFlag cmakeFlags then
      throw (
        lib.concatStrings [
          "coyote-nix: select application regions with rebuildRegions and writeFullImage,"
          " not CMake flags"
        ]
      )
    else
      cmakeFlags;
  appCmakeFlags =
    (if checkedAppRegionFlag then checkedCallerFlags else [ ])
    ++ regionSelectionFlags
    ++ [
      "-DFDEV_NAME:STRING=${boardProfile.platform}"
      "-DBUILD_APP:STRING=1"
      "-DBUILD_STATIC:STRING=0"
      "-DBUILD_SHELL:STRING=0"
      "-DEN_PR:STRING=1"
      "-DEN_SHELL_PBLOCK:STRING=${enShellPblock}"
      "-DSHELL_PATH=${shellPackage}"
    ];

  appExpectedBitstreams =
    map (
      region: "config_0/vfpga_c0_${toString region}.${boardProfile.twoStage.appPartialExtension}"
    ) implementedRegions
    ++ lib.optionals checkedWriteFullImage [ "config_0/full_image/cyt_top.pdi" ];
  isImplementationPolicyFlag = flag: builtins.match "^-DSHELL_PATH(:[^=]+)?=.*$" flag != null;
  appImplementationBaseFlags =
    builtins.filter (flag: !isImplementationPolicyFlag flag) appCmakeFlags
    ++ [
      "-DIMMUTABLE_IMPLEMENTATION_STAGES:BOOL=ON"
    ];
  implementationEnforceTiming = implementation.enforceTiming or false;
  checkedImplementationEnforceTiming =
    if builtins.isBool implementationEnforceTiming then
      implementationEnforceTiming
    else
      throw "coyote-nix: implementation.enforceTiming must be a Boolean when specified";
  # Timing failures are reported but do not reject validation by default.
  # Explicit true opts into timing enforcement; routing and DRC remain enforced.
  validationTimingFlag = if checkedImplementationEnforceTiming then "1" else "0";
  # A strict build fails when validation fails; otherwise the bitstreams are
  # built anyway and carry the validation result.
  checkedStrict =
    if !builtins.isBool strict then
      throw "coyote-nix: strict must be a Boolean"
    else
      lib.warnIf (
        implementation ? signoffClassification
      ) "coyote-nix: implementation.signoffClassification is no longer used and is ignored" strict;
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
    value != null
    && !(builtins.elem (lib.toUpper value) [
      ""
      "0"
      "OFF"
      "NO"
      "FALSE"
      "N"
      "IGNORE"
      "NOTFOUND"
    ])
    && !(lib.hasSuffix "-NOTFOUND" (lib.toUpper value));
  optimizedCompatibility = flagIsTrue (effectiveFlagValue "BUILD_OPT" cmakeFlags);
  requirePrVerify = flagIsTrue (effectiveFlagValue "REQUIRE_PR_VERIFY" appCmakeFlags);
  defaultDirectives = {
    opt = "project";
    place = "project";
    physOpt = "project";
    route = "project";
    postRoutePhysOpt = "project";
    finalRoute = "project";
  };
  implementationDirectives = defaultDirectives // (implementation.directives or { });
  implementationTopology = implementation.topology or checkedParentTopology;
  checkedImplementationTopology =
    if
      !(builtins.isAttrs implementationTopology)
      ||
        builtins.attrNames implementationTopology != [
          "configurations"
          "regions"
        ]
      || implementationTopology.configurations != 1
      || !builtins.isInt implementationTopology.regions
      || implementationTopology.regions < 1
      || implementationTopology.regions > 15
    then
      throw "coyote-nix: application topology must request one configuration and 1..15 regions"
    else if implementationTopology != checkedParentTopology then
      throw "coyote-nix: application topology must exactly match the exported shell topology"
    else
      implementationTopology;
  appRegionFlag = effectiveFlagValue "N_REGIONS" cmakeFlags;
  checkedAppRegionFlag =
    if appRegionFlag != null && appRegionFlag != toString checkedParentTopology.regions then
      throw "coyote-nix: N_REGIONS CMake flag must match the exact shell topology"
    else
      true;
  appSynthesizedCheckpoints = map (
    region: "checkpoints/config_0/user_synthed_c0_${toString region}.dcp"
  ) (lib.range 0 (checkedParentTopology.regions - 1));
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
      throw "coyote-nix: implementation.incrementalReference must be an immutable Nix derivation"
    else
      incrementalReference;
}
