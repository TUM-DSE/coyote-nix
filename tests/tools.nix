# The board and Xilinx tools: deployment, reconfiguration, programming,
# dev shell environment and embedded-tool wrappers.
q:
let
  inherit (q)
    lib
    coyote
    coyoteNixLib
    defaultCoyoteSourceChecks
    embeddedTestTools
    evalTools
    fakeXilinxShell
    pkgs
    runtimeTestTools
    x86Check
    ;
in
{
  driver-deployment =
    pkgs.runCommand "driver-deployment-check"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.bash
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.gawk
          pkgs.inetutils
          pkgs.jq
        ];
      }
      ''
        python3 ${../.}/tests/driver-deployment.py ${../.}
        python3 ${../.}/tests/deploy-reservations.py ${../.}
        python3 ${../.}/tests/hw-tools.py ${../.}
        touch "$out"
      '';

  program-cli-delegation =
    let
      programCli = pkgs.writeText "program-cli-under-test.sh" (
        lib.concatMapStrings builtins.readFile [
          ../nix/tools/coyote-common.sh
          ../nix/tools/program-cli.sh
        ]
      );
    in
    pkgs.runCommand "program-cli-delegation-check" { } ''
      bash ${./program-cli-delegation.sh} ${programCli}
      touch "$out"
    '';

  reconfigure-app =
    assert evalTools ? reconfigure-app;
    pkgs.runCommand "reconfigure-app-check"
      { nativeBuildInputs = [ runtimeTestTools.reconfigure-app ]; }
      ''
        bash ${./reconfigure-app.sh}
        touch $out
      '';

  deploy-hw-image-kind =
    pkgs.runCommand "deploy-hw-image-kind-check" { nativeBuildInputs = [ evalTools.deploy-hw ]; }
      ''
        bash ${./deploy-hw-image-kind.sh}
        touch $out
      '';

  dev-shell-xilinx-shell =
    let
      siteXilinxShell = pkgs.writeShellScriptBin "xilinx-shell" "exit 0";
      shell = coyoteNixLib.mkCoyoteDevShell {
        inherit pkgs;
        tools = evalTools;
        coyoteRoot = ../.;
        withXilinx = true;
        xilinxShell = siteXilinxShell;
      };
      export = "COYOTE_NIX_XILINX_SHELL=${siteXilinxShell}/bin/xilinx-shell";
    in
    # The dev shell exports the site's xilinx-shell and has it on PATH.
    assert pkgs.lib.assertMsg (builtins.elem siteXilinxShell shell.nativeBuildInputs)
      "xilinx-shell is missing from the dev shell packages";
    pkgs.runCommand "dev-shell-xilinx-shell" { } ''
      grep -F ${pkgs.lib.escapeShellArg export} ${pkgs.writeText "shell-hook" shell.shellHook}
      touch $out
    '';

  xilinx-embedded-wrappers =
    pkgs.runCommand "xilinx-embedded-wrappers"
      {
        nativeBuildInputs = [
          embeddedTestTools.embedded
          embeddedTestTools.xsdb
        ];
        COYOTE_NIX_XILINX_SHELL = fakeXilinxShell;
      }
      ''
        bash ${./xilinx-embedded-wrappers.sh}
        touch $out
      '';

  shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    cd ${../.}
    shellcheck -s bash nix/tools/*.sh tests/*.sh
    touch $out
  '';

  ${x86Check "coyote-hls-tool-selection"} =
    let
      toolsWithoutHls = evalTools // {
        vitis_hls = throw "Vitis HLS must not be evaluated for a Vivado-only stage";
      };
      selectionStage =
        requiresVitisHls:
        coyoteNixLib.mkCoyoteHwStagePackage {
          inherit pkgs requiresVitisHls;
          tools = toolsWithoutHls;
          coyoteRoot = coyote;
          hwSource = ../tests;
          xilinxShareRoot = "/nonexistent/xilinx";
          pname = "coyote-xilinx-tool-selection-eval";
          platform = "u280";
          coyotePlatform = "ultrascale";
          xilinxVersion = "2023.2";
        };
      vivadoOnlyEval = builtins.tryEval ((selectionStage false).drvPath);
      hlsRequiredEval = builtins.tryEval ((selectionStage true).drvPath);
    in
    assert vivadoOnlyEval.success;
    assert !hlsRequiredEval.success;
    defaultCoyoteSourceChecks.hlsToolSelectionContract;
}
