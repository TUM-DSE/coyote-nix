# Exporting a routed static checkpoint, and importing one from a checked
# contract.
scope:
let
  inherit (scope)
    lib
    pkgs
    version
    ;
in
{
  mkStaticExport =
    {
      pname,
      board,
      routedStage,
    }:
    pkgs.stdenvNoCC.mkDerivation {
      inherit pname version;
      dontUnpack = true;
      dontConfigure = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall

        mkdir -p "$out/checkpoints" "$out/reports" "$out/logs"
        cp -r ${routedStage}/checkpoints/. "$out/checkpoints/"
        if [ -d ${routedStage}/reports ]; then
          cp -r ${routedStage}/reports/. "$out/reports/"
        fi
        if [ -d ${routedStage}/logs ]; then
          cp -r ${routedStage}/logs/. "$out/logs/"
        fi
        install -m0644 ${routedStage}/checkpoints/static_routed_locked.dcp \
          "$out/checkpoints/static_routed_locked_${board.platform}.dcp"

        runHook postInstall
      '';
      meta = {
        description = "Coyote ${board.platform} static checkpoint export";
        platforms = [ "x86_64-linux" ];
      };
    };

  mkStaticImport =
    {
      pname,
      board,
      contract,
    }:
    pkgs.runCommand pname
      {
        inherit version;
        nativeBuildInputs = [ pkgs.python3 ];
        passthru.coyoteStaticCheckpoint = {
          api = "coyote-nix.u280-static-checkpoint/v1";
          failClosed = true;
          board = board.board;
          architecture = board.fpgaArchitecture;
          part = board.fpgaPart;
          toolVersion = board.xilinxVersion;
          sourceStage = toString contract.stage;
          inherit (contract)
            checkpointSha256
            coyoteSourceId
            fixedRouteNets
            ;
          staticLock = {
            level = "routing";
            protectedScope = "outside:inst_shell";
          };
          applicationLink = {
            reconfigurableCell = "inst_shell";
            preservePartitionPins = true;
            rejectProtectedStaticDrift = true;
          };
        };
      }
      ''
        python3 ${../../nix/tools/import-u280-static-checkpoint.py} \
          ${lib.escapeShellArg (toString contract.stage)} "$out" \
          --checkpoint-sha256 ${lib.escapeShellArg contract.checkpointSha256} \
          --fixed-route-nets ${toString contract.fixedRouteNets} \
          --board ${lib.escapeShellArg board.board} \
          --architecture ${lib.escapeShellArg board.fpgaArchitecture} \
          --part ${lib.escapeShellArg board.fpgaPart} \
          --tool-version ${lib.escapeShellArg board.xilinxVersion} \
          --reconfigurable-cell inst_shell
      '';
}
