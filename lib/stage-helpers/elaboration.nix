# Application elaboration: Vivado elaborates the application project.
scope:
let
  inherit (scope)
    baseCoyoteRoot
    coyoteRoot
    coyoteSourceDelta
    hwSource
    lib
    mkStage
    pkgs
    ;
in
rec {
  appElaborationTool = ../../nix/tools/coyote-app-elaboration.tcl;

  mkAppElaborationStage =
    {
      pname,
      board,
      xilinxVersion,
      cmakeFlags,
      buildApp,
      buildShell,
      preBuildSetup ? "",
      canonicalBuildDependency ? true,
      synthesizeBlockDesigns ? false,
    }:
    let
      expectedBuildApp = if buildApp then "1" else "0";
      expectedBuildShell = if buildShell then "1" else "0";
      metadata = pkgs.writeText "${pname}.json" (
        builtins.toJSON {
          schemaVersion = 1;
          api = "coyote-nix.app-elaboration/v1";
          kind = "coyote-app-rtl-elaboration";
          board = board.board;
          platform = board.platform;
          fpgaArchitecture = board.fpgaArchitecture;
          fpgaPart = board.fpgaPart;
          inherit xilinxVersion;
          flow = {
            inherit buildApp buildShell;
            rtlOnly = !synthesizeBlockDesigns;
            synthesis = synthesizeBlockDesigns;
            applicationRtlOnly = true;
            inherit synthesizeBlockDesigns;
            implementation = false;
          };
          sourceManagementMode = "All";
          coyoteSource = toString coyoteRoot;
          coyoteSourceId = builtins.hashString "sha256" (
            builtins.unsafeDiscardStringContext (toString coyoteRoot)
          );
          baseCoyoteSource = toString baseCoyoteRoot;
          baseCoyoteSourceId = builtins.hashString "sha256" (
            builtins.unsafeDiscardStringContext (toString baseCoyoteRoot)
          );
          coyoteSourceDeltaId = lib.mapNullable (delta: delta.contractId) coyoteSourceDelta;
          hardwareSource = toString hwSource;
          units = "reports/app-elaboration/units.tsv";
          completion = "reports/app-elaboration/complete";
        }
      );
    in
    mkStage {
      inherit
        pname
        board
        xilinxVersion
        cmakeFlags
        preBuildSetup
        ;
      buildCommands = [
        "make project"
        ''
          vivado -mode tcl -source ${appElaborationTool} -notrace -tclargs \
            "$build_dir/base.tcl" "$build_dir/reports/app-elaboration" \
            '${board.board}' '${board.fpgaPart}' '${expectedBuildApp}' '${expectedBuildShell}' \
            '${if synthesizeBlockDesigns then "1" else "0"}'
        ''
      ];
      expectedPaths = [
        "reports/app-elaboration/units.tsv"
        "reports/app-elaboration/complete"
      ];
      nativeBuildInputs = [ pkgs.jq ];
      checkTimingLog = false;
      extraInstallPhase = ''
        mkdir -p "$out/reports/app-elaboration"
        cp "$build_dir/reports/app-elaboration/units.tsv" \
          "$out/reports/app-elaboration/units.tsv"
        cp "$build_dir/reports/app-elaboration/complete" \
          "$out/reports/app-elaboration/complete"
        cp ${metadata} "$out/metadata/elaboration.json"
      '';
      extraAttrs = {
        passthru.coyoteAppElaboration = {
          api = "coyote-nix.app-elaboration/v1";
          board = board.board;
          part = board.fpgaPart;
          inherit
            xilinxVersion
            buildApp
            buildShell
            canonicalBuildDependency
            ;
          rtlOnly = !synthesizeBlockDesigns;
          inherit synthesizeBlockDesigns;
          metadata = "metadata/elaboration.json";
          completion = "reports/app-elaboration/complete";
        };
      };
      description = "Coyote ${board.platform} application RTL elaboration gate";
    };
}
