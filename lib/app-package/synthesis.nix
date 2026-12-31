# Elaboration, application synthesis and the implementation inputs.
scope:
let
  inherit (scope)
    appCmakeFlags
    appElaborationEnabled
    appSynthesizedCheckpoints
    boardProfile
    checkedParentTopology
    checkedUserProjectDelta
    installCheckpointReports
    lib
    mkAppElaborationStage
    mkStage
    pkgs
    pname
    shellPackage
    synthesizeBlockDesigns
    validateShellPackage
    xilinxVersion
    ;
in
rec {
  stageNativeBuildInputs = [ pkgs.jq ];

  elaboration =
    if !appElaborationEnabled then
      null
    else
      mkAppElaborationStage {
        pname = "${pname}-elaboration";
        board = boardProfile;
        inherit xilinxVersion synthesizeBlockDesigns;
        cmakeFlags = appCmakeFlags;
        preBuildSetup = validateShellPackage;
        buildApp = true;
        buildShell = false;
      };

  synth = mkStage {
    pname = "${pname}-synth";
    board = boardProfile;
    inherit xilinxVersion;
    cmakeFlags = appCmakeFlags;
    preBuildSetup =
      validateShellPackage
      + lib.optionalString appElaborationEnabled ''
        test -f ${elaboration}/reports/app-elaboration/complete
        test "$(cat ${elaboration}/reports/app-elaboration/complete)" = \
          'coyote-nix.app-elaboration/v1'
        jq -e \
          --arg board '${boardProfile.board}' \
          --arg part '${boardProfile.fpgaPart}' \
          '.api == "coyote-nix.app-elaboration/v1"
           and .board == $board
           and .fpgaPart == $part
           and .flow.buildApp == true
           and .flow.buildShell == false
           and .flow.rtlOnly == ${if synthesizeBlockDesigns then "false" else "true"}
           and .flow.synthesis == ${if synthesizeBlockDesigns then "true" else "false"}
           and .flow.applicationRtlOnly == true
           and .flow.synthesizeBlockDesigns == ${if synthesizeBlockDesigns then "true" else "false"}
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
    expectedPaths = appSynthesizedCheckpoints;
    nativeBuildInputs = stageNativeBuildInputs;
    extraInstallPhase = installCheckpointReports {
      checkpointDirs = [ "config_0" ];
      reportDirs = [ "config_0" ];
    };
    description = "Coyote ${boardProfile.platform} BUILD_APP synthesis stage";
  };

  implementationInputs =
    pkgs.runCommand "${pname}-implementation-inputs"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        mkdir -p "$out/checkpoints/config_0"
        bash ${../../nix/tools/prepare-app-shell-inputs.sh} assemble ${shellPackage} "$out"
        bash ${../../nix/tools/copy-config-region-checkpoints.sh} \
          ${synth}/checkpoints/config_0 "$out/checkpoints/config_0" \
          ${toString checkedParentTopology.regions}
      '';
}
