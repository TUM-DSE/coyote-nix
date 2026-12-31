# The image build stages' helper scripts and their evidence, on fixtures.
q:
let
  inherit (q)
    lib
    artifactManifestSnippet
    bitgenCompletionSnippet
    coyote
    evalTools
    evalV80MultiRegionCustomClockShell
    evalV80MultiRegionShell
    evalV80StaticCheckpoints
    fakeV80StaticBuild
    invalidV80StaticGenerationEval
    pkgs
    twoStageContractFixture
    twoStagePhaseScripts
    x86Check
    ;
  # A test script of the stage runner with fixture tool settings.
  stageRunnerCheck =
    name: script: extraInputs:
    pkgs.runCommand name
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.cmake
          pkgs.coreutils
          pkgs.gawk
          pkgs.gnugrep
          pkgs.gnused
          pkgs.jq
          pkgs.time
        ]
        ++ extraInputs;
        FDEV_NAME = "fixture";
        COYOTE_NIX_HW_CORES = 3;
        COYOTE_NIX_TIME = "${pkgs.time}/bin/time";
        COYOTE_NIX_CHECK_TIMING_LOG = 0;
        COYOTE_NIX_XILINX_VERSION = "fixture";
      }
      ''
        export COYOTE_NIX_XILINX_SHARE_ROOT="$TMPDIR/xilinx"
        bash ${script} ${evalTools.coyoteStageRunner}
        touch $out
      '';
  bitgenSnippet = pkgs.writeText "bitgen-completion.sh" bitgenCompletionSnippet;
in
{
  u280-app-elaboration-contract =
    pkgs.runCommand "u280-app-elaboration-contract"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.gawk
          pkgs.tcl
        ];
      }
      ''
        cd ${../.}
        bash tests/app-elaboration.sh nix/tools/coyote-app-elaboration.tcl
        touch "$out"
      '';

  protected-static-integrity =
    pkgs.runCommand "protected-static-integrity-contract"
      {
        nativeBuildInputs = [
          pkgs.coreutils
          pkgs.jq
          pkgs.tcl
        ];
      }
      ''
        bash ${./protected-static-integrity.sh} ${./protected-static-integrity.tcl} \\
          ${../nix/tools/coyote-protected-static-integrity.tcl}
        touch $out
      '';

  coprocessor-metadata =
    pkgs.runCommand "coprocessor-metadata"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
          pkgs.gnused
        ];
      }
      ''
        cd ${../.}
        bash tests/coprocessor-metadata.sh
        touch $out
      '';

  synthesis-assessment-result =
    pkgs.runCommand "synthesis-assessment-result-check"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.gawk
          pkgs.jq
        ];
      }
      ''
        cd ${../.}
        bash tests/synthesis-assessment-result.sh \
          nix/tools/assess-synthesis-analysis-result.sh \
          nix/tools/check-synthesis-assessment-result.sh
        touch $out
      '';

  timing-oracle-result =
    pkgs.runCommand "timing-oracle-result-check"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
      }
      ''
        cd ${../.}
        bash tests/timing-oracle-result.sh nix/tools/check-timing-oracle-result.sh
        touch $out
      '';

  resident-service-metadata =
    pkgs.runCommand "resident-service-metadata"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
          pkgs.gnused
        ];
      }
      ''
        cd ${../.}
        bash tests/resident-service-metadata.sh
        touch $out
      '';

  u280-static-checkpoint-import =
    pkgs.runCommand "u280-static-checkpoint-import-check"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
          pkgs.python3
        ];
      }
      ''
        cd ${../.}
        bash tests/u280-static-checkpoint-import.sh \
          nix/tools/import-u280-static-checkpoint.py
        touch "$out"
      '';

  v80-static-checkpoint-package =
    assert !invalidV80StaticGenerationEval.success;
    pkgs.runCommand "v80-static-checkpoint-package-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
      bash ${./v80-static-checkpoint-package.sh} ${fakeV80StaticBuild} ${evalV80StaticCheckpoints}
      touch $out
    '';

  region-layout = import ./region-layout.nix { inherit pkgs; };

  initial-configuration-reference =
    pkgs.runCommand "initial-configuration-reference" { nativeBuildInputs = [ pkgs.jq ]; }
      ''
        bash ${./initial-configuration-reference.sh} ${../nix/tools/prepare-app-shell-inputs.sh}
        touch $out
      '';

  # The V80 static clock: 333 MHz by default and for 250, other values kept;
  # region shells pass their own clock to the static synthesis.
  v80-static-clock-configuration =
    let
      shellFlags = [
        "-DFDEV_NAME:STRING=v80"
        "-DBUILD_APP:STRING=0"
        "-DBUILD_STATIC:STRING=0"
        "-DBUILD_SHELL:STRING=1"
        "-DEN_PR:STRING=1"
        "-DEN_SHELL_PBLOCK:STRING=0"
        "-DN_CONFIG:STRING=1"
        "-DN_REGIONS:STRING=3"
        "-DPCIE_GEN:STRING=4"
      ];
      expect =
        expected: flags:
        let
          arguments = lib.escapeShellArgs ([ expected ] ++ flags);
        in
        "bash ${./effective-sclk.sh} ${./v80-clock-probe} ${arguments}\n";
      staticFlags = shell: shell.coyoteTwoStage.stages.staticSynthCmakeFlags;
      clock = shell: toString shell.coyoteTwoStage.shellClockFrequencyMHz;
      customClockShell = evalV80MultiRegionCustomClockShell;
    in
    pkgs.runCommand "v80-static-clock-configuration"
      {
        nativeBuildInputs = [ pkgs.cmake ];
        COYOTE_ROOT = coyote;
      }
      (
        expect "333" shellFlags
        + expect "333" (shellFlags ++ [ "-DSCLK_F:STRING=250" ])
        + expect "375" (shellFlags ++ [ "-DSCLK_F:STRING=375" ])
        + expect (clock evalV80MultiRegionShell) (staticFlags evalV80MultiRegionShell)
        + expect (clock customClockShell) (staticFlags customClockShell)
        + "touch $out\n"
      );

  region-checkpoint-copy = pkgs.runCommand "region-checkpoint-copy" { } ''
    bash ${./region-checkpoint-copy.sh} ${../nix/tools/copy-config-region-checkpoints.sh}
    touch $out
  '';

  # The image paths the deployment tools and consumers program.
  two-stage-contract-unit =
    pkgs.runCommand "two-stage-contract-unit" { nativeBuildInputs = [ pkgs.jq ]; }
      ''
        jq -e '
          .u280.shellBitstreams == ["cyt_top.bit", "shell_top.bin", "config_0/vfpga_c0_0.bin"]
          and .u280.appBitstreams == ["config_0/vfpga_c0_0.bin"]
          and .v80.shellBitstreams == ["cyt_top.pdi", "config_0/vfpga_c0_0.pdi"]
          and .v80.appBitstreams == ["config_0/vfpga_c0_0.pdi"]
        ' ${twoStageContractFixture} >/dev/null
        touch $out
      '';

  bitgen-completion-contract =
    pkgs.runCommand "bitgen-completion-contract"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.jq
        ];
      }
      ''
        bash ${./bitgen-completion-contract.sh} ${bitgenSnippet}
        touch $out
      '';

  implementation-gate-policy = import ./implementation-gate-policy.nix { inherit pkgs; };

  app-link-integrity-policy =
    pkgs.runCommand "app-link-integrity-policy"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.gnugrep
          pkgs.jq
        ];
      }
      ''
        bash ${./app-link-integrity-policy.sh} ${../nix/tools/check-app-link-integrity.sh}
        touch "$out"
      '';

  app-retained-regions-policy =
    pkgs.runCommand "app-retained-regions-policy"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.gnugrep
          pkgs.jq
        ];
      }
      ''
        bash ${./app-retained-regions-policy.sh} ${../nix/tools/check-app-retained-regions.sh}
        touch "$out"
      '';

  placement-diagnosis-contract =
    pkgs.runCommand "placement-diagnosis-contract"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.jq
        ];
      }
      ''
        bash ${./placement-diagnosis.sh} \
          ${../nix/tools/coyote-placement-diagnosis.py}
        touch "$out"
      '';

  stage-execution-evidence =
    stageRunnerCheck "stage-execution-evidence-contract" ./stage-execution-evidence.sh
      [ ];
  timing-policy-propagation =
    stageRunnerCheck "timing-policy-propagation-contract" ./timing-policy-propagation.sh
      [
        pkgs.findutils
        pkgs.tcl
      ];

  two-stage-artifact-manifest-unit =
    pkgs.runCommand "two-stage-artifact-manifest-unit"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        mkdir -p "$out/checkpoints/nested" "$out/bitstreams/config_0"
        printf 'checkpoint\n' > "$out/checkpoints/nested/file with spaces.dcp"
        printf 'partial\n' > "$out/bitstreams/config_0/vfpga.bin"
        ${artifactManifestSnippet}
        jq -e '
          length == 2
          and map(.path) == [
            "checkpoints/nested/file with spaces.dcp",
            "bitstreams/config_0/vfpga.bin"
          ]
          and all(.[]; .sha256 | test("^[0-9a-f]{64}$"))
        ' "$out/artifacts.json" >/dev/null
      '';

  # Every generated stage script parses.
  ${x86Check "two-stage-generated-shell-syntax"} =
    pkgs.runCommand "two-stage-generated-shell-syntax" { }
      (
        lib.concatMapStrings (script: "${pkgs.bash}/bin/bash -n ${script}\n") twoStagePhaseScripts
        + "touch $out\n"
      );
}
