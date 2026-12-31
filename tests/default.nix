# Flake checks.
q:
let
  inherit (q)
    artifactManifestSnippet
    bitgenCompletionSnippet
    coyote
    coyoteDeltaArguments
    coyoteDeltaBase
    coyoteDeltaCandidate
    coyoteNixLib
    defaultCoyoteSourceChecks
    embeddedTestTools
    evalBoardPackages
    evalDeltaImportedU280Static
    evalDeltaU280App
    evalImportedU280Static
    evalReusedV80Synthesis
    evalTools
    evalU280App
    evalU280Shell
    evalV80App
    evalV80AppPortfolio
    evalV80AppRetuned
    evalV80ElaboratedApp
    evalV80MaxRegionShell
    evalV80MultiRegionApp
    evalV80MultiRegionApuShell
    evalV80MultiRegionCustomClockShell
    evalV80MultiRegionDefaultClockShell
    evalV80MultiRegionExternalStaticShell
    evalV80MultiRegionShell
    evalV80RebuildRegionApp
    evalV80Shell
    evalV80ShellRetuned
    evalV80ShellRouteRetuned
    evalV80StaticCheckpoints
    fakeR5Deployment
    fakeV80StaticBuild
    fakeXilinxShell
    invalidCoyoteDeltaRevisionEval
    invalidDeltaMismatchedBaseEval
    invalidDeltaV80AppEval
    invalidDeltaWithoutImportedStaticEval
    invalidLegacyU280StaticEval
    invalidMismatchedCoyoteAppEval
    invalidRouteSelectionEval
    invalidSynthesisAnalysisEval
    invalidTimingOracleEval
    invalidU280MultiRegionEval
    invalidUnboundedPortfolioEval
    invalidUnverifiedDeltaAppEval
    invalidV80AppRegionFlagEval
    invalidV80AppTopologyEval
    invalidV80RebuildRegionEvals
    invalidV80RegionLimitEval
    invalidV80ShellRegionFlagEval
    invalidV80StaticGenerationEval
    invalidV80TopologyEval
    mismatchedAppBoardEval
    mismatchedBootEval
    phaseScript
    pkgs
    runtimeTestTools
    self
    treefmtEval
    twoStageContractFixture
    twoStagePhaseScripts
    verifiedCoyoteUserProjectDelta
    x86Check
    xilplmiSparseIpiToolData
    xilplmiVendorSources
    ;
in
{
  coyote-source-delta =
    assert coyoteNixLib ? mkCoyoteSourceDelta;
    assert !invalidCoyoteDeltaRevisionEval.success;
    assert verifiedCoyoteUserProjectDelta.coyoteSourceDelta.kind == "verified-coyote-source-delta";
    assert verifiedCoyoteUserProjectDelta.coyoteSourceDelta.failClosed;
    assert
      verifiedCoyoteUserProjectDelta.coyoteSourceDelta.base.sourceId == coyoteDeltaArguments.baseSourceId;
    assert
      verifiedCoyoteUserProjectDelta.coyoteSourceDelta.candidate.sourceId
      == coyoteDeltaArguments.candidateSourceId;
    pkgs.runCommand "coyote-source-delta-check"
      {
        nativeBuildInputs = [
          pkgs.diffutils
          pkgs.git
          pkgs.jq
          pkgs.python3
        ];
      }
      ''
        delta_tool=${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.verificationTool}
        delta_proof=${verifiedCoyoteUserProjectDelta}
        verify_proof() {
          python3 "$delta_tool" verify \
            --base-source ${coyoteDeltaBase} \
            --candidate-source ${coyoteDeltaCandidate} \
            --patch ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.path} \
            --base-source-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.base.sourceId} \
            --candidate-source-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.candidate.sourceId} \
            --base-revision ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.base.revision} \
            --candidate-revision ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.candidate.revision} \
            --patch-sha256 ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.sha256} \
            --policy ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.policy} \
            --policy-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.policyId} \
            --delta-contract-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.contractId} \
            ${
              pkgs.lib.concatMapStringsSep " \\\n                  " (
                path: "--changed-path ${pkgs.lib.escapeShellArg path}"
              ) verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.changedPaths
            } \
            --proof "$1"
        }
        expect_rejection() {
          label="$1"
          shift
          if "$@" >"$TMPDIR/$label.stdout" 2>"$TMPDIR/$label.stderr"; then
            echo "ERROR: source-delta verifier accepted $label" >&2
            exit 1
          fi
          grep -F 'ERROR:' "$TMPDIR/$label.stderr" >/dev/null
        }

        verify_proof "$delta_proof"
        diff --no-dereference --recursive ${coyoteDeltaCandidate}/ "$delta_proof/source/"
        jq -e '
          .failClosed == true
          and .outcome == "accepted"
          and .base.revision == "d0e293778b2e14c3b69c3e9e6295b10dabafe24e"
          and .candidate.revision == "a2ea6a76e93e526fc264d4a8eaa11291fc2f33e8"
          and [.changedPaths[].path] == [
            "scripts/cr_prjcts/cr_user.tcl.in",
            "tests/user_project_source_management/template_contract.tcl"
          ]
          and (.treeManifest.sha256 | test("^[0-9a-f]{64}$"))
          and (.contractId | test("^[0-9a-f]{64}$"))
          and (.policy.id | test("^[0-9a-f]{64}$"))
        ' "$delta_proof/metadata/delta.json" >/dev/null
        jq -e '
          .api == "coyote-nix.coyote-source-delta-completion/v1"
          and .failClosed == true
          and .outcome == "accepted"
          and .deltaContractId == "${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.contractId}"
        ' "$delta_proof/metadata/complete.json" >/dev/null

        cp -a "$delta_proof" "$TMPDIR/tampered-source"
        chmod -R u+w "$TMPDIR/tampered-source"
        printf '\nsource tamper\n' >> \
          "$TMPDIR/tampered-source/source/scripts/cr_prjcts/cr_user.tcl.in"
        expect_rejection tampered-source verify_proof "$TMPDIR/tampered-source"

        cp -a "$delta_proof" "$TMPDIR/unexpected-entry"
        chmod -R u+w "$TMPDIR/unexpected-entry"
        : > "$TMPDIR/unexpected-entry/uncontracted"
        expect_rejection unexpected-proof-entry verify_proof "$TMPDIR/unexpected-entry"

        cp ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.path} \
          "$TMPDIR/tampered.patch"
        chmod u+w "$TMPDIR/tampered.patch"
        printf '\n# tamper\n' >> "$TMPDIR/tampered.patch"
        expect_rejection tampered-patch \
          python3 "$delta_tool" verify \
            --base-source ${coyoteDeltaBase} \
            --candidate-source ${coyoteDeltaCandidate} \
            --patch "$TMPDIR/tampered.patch" \
            --base-source-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.base.sourceId} \
            --candidate-source-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.candidate.sourceId} \
            --base-revision ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.base.revision} \
            --candidate-revision ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.candidate.revision} \
            --patch-sha256 ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.sha256} \
            --policy ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.policy} \
            --policy-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.policyId} \
            --delta-contract-id ${verifiedCoyoteUserProjectDelta.coyoteSourceDelta.contractId} \
            ${
              pkgs.lib.concatMapStringsSep " \\\n                  " (
                path: "--changed-path ${pkgs.lib.escapeShellArg path}"
              ) verifiedCoyoteUserProjectDelta.coyoteSourceDelta.patch.changedPaths
            } \
            --proof "$delta_proof"

        touch "$out"
      '';

  ${x86Check "coyote-source-delta-package-api"} =
    assert !invalidDeltaV80AppEval.success;
    assert !invalidMismatchedCoyoteAppEval.success;
    assert !invalidUnverifiedDeltaAppEval.success;
    assert !invalidDeltaWithoutImportedStaticEval.success;
    assert !invalidDeltaMismatchedBaseEval.success;
    assert evalDeltaU280App.coyoteTwoStage.coyoteSource == toString coyoteDeltaBase;
    assert
      evalDeltaU280App.coyoteTwoStage.effectiveUserProjectCoyoteSource
      == toString verifiedCoyoteUserProjectDelta.coyoteSourceDelta.source;
    assert
      evalDeltaU280App.coyoteTwoStage.coyoteSourceDelta.contractId
      == verifiedCoyoteUserProjectDelta.coyoteSourceDelta.contractId;
    assert
      evalDeltaU280App.coyoteTwoStage.physical.linkIntegrity.api
      == "coyote-nix.protected-static-integrity/v1";
    assert evalDeltaU280App.coyoteTwoStage.physical.linkIntegrity.failClosed;
    assert
      evalDeltaU280App.coyoteTwoStage.stages.elaboration.coyoteBuildSource.baseSource
      == toString coyoteDeltaBase;
    assert
      evalDeltaU280App.coyoteTwoStage.stages.elaboration.coyoteBuildSource.effectiveSource
      == toString verifiedCoyoteUserProjectDelta.coyoteSourceDelta.source;
    assert
      evalDeltaImportedU280Static."example-delta-imported-u280-static".coyoteStaticCheckpoint.coyoteSourceId
      == coyoteDeltaArguments.baseSourceId;
    assert
      evalDeltaImportedU280Static."example-delta-imported-u280-elaboration".coyoteBuildSource.coyoteSourceDeltaId
      == verifiedCoyoteUserProjectDelta.coyoteSourceDelta.contractId;
    assert
      evalDeltaImportedU280Static."example-delta-imported-u280-synth".coyoteBuildSource.effectiveSource
      == toString verifiedCoyoteUserProjectDelta.coyoteSourceDelta.source;
    pkgs.runCommand "coyote-source-delta-package-api"
      {
        nativeBuildInputs = [ pkgs.gnugrep ];
      }
      ''
        app_elaboration=${phaseScript "delta-app-elaboration.sh" evalDeltaU280App.coyoteTwoStage.stages.elaboration.buildPhase}
        app_link=${phaseScript "delta-app-link.sh" evalDeltaU280App.coyoteTwoStage.stages.link.buildPhase}
        app_place=${phaseScript "delta-app-place.sh" evalDeltaU280App.coyoteTwoStage.stages.place.buildPhase}
        app_route=${phaseScript "delta-app-route.sh" evalDeltaU280App.coyoteTwoStage.stages.route.buildPhase}
        integrated_elaboration=${
          phaseScript "delta-integrated-elaboration.sh"
            evalDeltaImportedU280Static."example-delta-imported-u280-elaboration".buildPhase
        }
        integrated_routed=${
          phaseScript "delta-integrated-routed.sh"
            evalDeltaImportedU280Static."example-delta-imported-u280-routed".buildPhase
        }
        integrated_final=${
          phaseScript "delta-integrated-final.sh"
            evalDeltaImportedU280Static."example-delta-imported-u280".buildPhase
        }

        for script in "$app_elaboration" "$app_link" "$app_place" "$app_route" \
          "$integrated_elaboration" "$integrated_routed" "$integrated_final"; do
          grep -F 'coyote-source-delta.py' "$script" >/dev/null
          grep -F ' verify ' "$script" >/dev/null
        done
        for descriptor in \
          "link:$app_link" \
          "place:$app_place" \
          "route:$app_route"; do
          phase="''${descriptor%%:*}"
          script="''${descriptor#*:}"
          grep -F 'coyote-protected-static-integrity.tcl' "$script" >/dev/null
          grep -F "source-delta-$phase" "$script" >/dev/null
        done
        grep -F 'reports/source-delta-link' "$integrated_routed" >/dev/null
        grep -F 'reports/source-delta-place' "$integrated_routed" >/dev/null
        grep -F 'reports/source-delta-route' "$integrated_routed" >/dev/null
        grep -F 'routed stage lacks $phase protected-static integrity evidence' \
          "$integrated_final" >/dev/null
        touch "$out"
      '';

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
        builtins.readFile ../nix/tools/coyote-common.sh + builtins.readFile ../nix/tools/program-cli.sh
      );
    in
    pkgs.runCommand "program-cli-delegation-check" { } ''
      bash ${../tests/program-cli-delegation.sh} ${programCli}
      touch "$out"
    '';

  ${x86Check "subdivision-reference"} = import ../tests/subdivision-reference.nix {
    inherit pkgs;
    coyoteLib = coyoteNixLib;
  };

  r5-elf-readonly-data =
    pkgs.runCommand "r5-elf-readonly-data"
      {
        nativeBuildInputs = [ (pkgs.python3.withPackages (packages: [ packages.pyelftools ])) ];
      }
      ''
        python3 -I ${../tests/r5-elf-readonly-data.py} ${../nix/tools/check-r5-elf.py} > "$out"
      '';

  xilplmi-sparse-ipi-regression = import ../tests/xilplmi-sparse-ipi.nix {
    inherit pkgs;
    toolData = xilplmiSparseIpiToolData;
    vendorSources = xilplmiVendorSources;
  };

  ${x86Check "driver-package-variants"} = import ../tests/driver-package-variants.nix {
    inherit pkgs;
    flakeLib = coyoteNixLib;
  };

  ${x86Check "examples"} = import ../tests/examples.nix { inherit pkgs coyoteNixLib; };

  ${x86Check "coyote-driver-build"} = coyoteNixLib.mkCoyoteDriverPackage {
    inherit pkgs;
    coyoteRoot = coyote;
    pname = "coyote-driver-build-check";
    targetPlatform = "ultrascale_plus";
    driverKernel = pkgs.linuxPackages.kernel;
  };

  coyote-app-link-integrity = defaultCoyoteSourceChecks.appLinkIntegrityContract;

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

  coyote-resident-control-render = defaultCoyoteSourceChecks.renderContract;

  coyote-coprocessor-render = defaultCoyoteSourceChecks.coprocessorRenderContract;

  coyote-route-validation-contract = defaultCoyoteSourceChecks.routeValidationContract;

  coyote-qdma-write-wrapper = defaultCoyoteSourceChecks.qdmaWriteWrapperSimulation;

  coyote-qdma-read-wrapper = defaultCoyoteSourceChecks.qdmaReadWrapperSimulation;

  coyote-resident-discovery = defaultCoyoteSourceChecks.residentDiscoverySimulation;

  coyote-coprocessor-control = defaultCoyoteSourceChecks.coprocessorControlSimulation;

  coyote-axi-tie-off = defaultCoyoteSourceChecks.axiTieOffSimulation;

  coyote-r5-provider = defaultCoyoteSourceChecks.r5ProviderSimulation;

  coyote-r5-provider-stack = defaultCoyoteSourceChecks.r5ProviderStackLint;

  coyote-r5-platform-render = defaultCoyoteSourceChecks.r5PlatformRenderContract;

  coyote-scalar-timing-group-contracts = defaultCoyoteSourceChecks.scalarTimingGroupContracts;

  coyote-resident-control-splitter = defaultCoyoteSourceChecks.splitterSimulation;

  coyote-resident-control-host-api = defaultCoyoteSourceChecks.hostApiCompile;

  coyote-u280-generated-physical-tcl = defaultCoyoteSourceChecks.physicalTclGeneration;

  reconfigure-app =
    assert evalTools ? reconfigure-app;
    pkgs.runCommand "reconfigure-app-check" { } ''
      printf 'partial image\n' > "$TMPDIR/application.bin"
      ${runtimeTestTools.reconfigure-app}/bin/reconfigure-app \
        --dry-run --device 2 --vfpga 3 "$TMPDIR/application.bin" \
        | grep -F "COYOTE_RECONFIGURE_APP_READY device=2 vfpga=3 image=$TMPDIR/application.bin" >/dev/null
      if ${runtimeTestTools.reconfigure-app}/bin/reconfigure-app --dry-run "$TMPDIR/application.bit" >/dev/null 2>&1; then
        echo "ERROR: reconfigure-app accepted a full-image extension" >&2
        exit 1
      fi
      touch $out
    '';

  deploy-hw-image-kind = pkgs.runCommand "deploy-hw-image-kind-check" { } ''
    printf 'partial image\n' > "$TMPDIR/application.bin"
    set +e
    output="$(FPGA_BDF=0000:00:00.0 ${evalTools.deploy-hw}/bin/deploy-hw "$TMPDIR/application.bin" 2>&1)"
    status=$?
    set -e
    test "$status" -ne 0
    printf '%s\n' "$output" | grep -F 'deploy-hw requires a full .bit or .pdi image' >/dev/null
    if printf '%s\n' "$output" | grep -F '[1/7]' >/dev/null; then
      echo "ERROR: deploy-hw began side effects before rejecting a partial image" >&2
      exit 1
    fi
    touch $out
  '';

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
        cd "$TMPDIR"
        tclsh ${../tests/protected-static-integrity.tcl} \
          ${../nix/tools/coyote-protected-static-integrity.tcl}
        gate="$TMPDIR/protected-static-integrity-fixture/gate.json"
        rejected="$TMPDIR/protected-static-integrity-fixture/rejected-gate.json"
        jq -e '
          .schemaVersion == 1
          and .api == "coyote-nix.protected-static-integrity/v1"
          and .kind == "coyote-protected-static-integrity"
          and .failClosed == true
          and .outcome == "accepted"
          and .phase == "route"
          and .partitionPaths == ["inst_shell"]
          and .partitionPins.identical == true
          and .partitionPins.reference == .partitionPins.candidate
          and .partitionPins.reference.objectCount == 2
          and .protectedStatic.placement.identical == true
          and .protectedStatic.placement.reference.objectCount == 2
          and .protectedStatic.routing.identical == true
          and .protectedStatic.routing.reference.objectCount == 2
          and (.evidence | length) == 6
          and .reasons == []
        ' "$gate" >/dev/null
        jq -e '
          .failClosed == true
          and .outcome == "rejected"
          and .partitionPins.identical == false
          and (.reasons | length) > 0
        ' "$rejected" >/dev/null
        while IFS=$'\t' read -r path expected; do
          test "$(sha256sum "$TMPDIR/protected-static-integrity-fixture/$path" | cut -d' ' -f1)" = \
            "$expected"
        done < <(jq -r '.evidence[] | [.path, .sha256] | @tsv' "$gate")
        touch "$out"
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
    in
    pkgs.runCommand "dev-shell-xilinx-shell" { } ''
      grep -F ${pkgs.lib.escapeShellArg "COYOTE_NIX_XILINX_SHELL=${siteXilinxShell}/bin/xilinx-shell"} ${pkgs.writeText "shell-hook" shell.shellHook}
      ${pkgs.lib.optionalString (
        !(builtins.elem siteXilinxShell shell.nativeBuildInputs)
      ) "echo 'xilinx-shell is missing from the dev shell packages' >&2; exit 1"}
      touch "$out"
    '';

  shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    cd ${../.}
    shellcheck -s bash nix/tools/*.sh tests/*.sh
    touch $out
  '';

  xilinx-embedded-wrappers = pkgs.runCommand "xilinx-embedded-wrappers" { } ''
    export COYOTE_NIX_XILINX_VERSION=2025.1
    export COYOTE_NIX_XILINX_SHELL=${fakeXilinxShell}
    test "$(${embeddedTestTools.embedded}/bin/armr5-none-eabi-gcc --version)" = \
      'armr5-none-eabi-gcc --version'
    test "$(${embeddedTestTools.embedded}/bin/armr5-none-eabi-readelf -h probe.elf)" = \
      'armr5-none-eabi-readelf -h probe.elf'
    test "$(${embeddedTestTools.embedded}/bin/bootgen -arch versal)" = \
      'bootgen -arch versal'
    test "$(${embeddedTestTools.xsdb}/bin/xsdb -eval 'puts {hello world}')" = \
      'xsdb -eval puts {hello world}'
    if COYOTE_NIX_XILINX_VERSION=2024.2 \
      ${embeddedTestTools.embedded}/bin/bootgen -help >/dev/null 2>&1; then
      echo "ERROR: wrapper accepted an absent Vitis version" >&2
      exit 1
    fi
    touch $out
  '';

  r5-bif-policy = pkgs.runCommand "r5-bif-policy" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    python3 ${../nix/tools/versal-r5-bif.py} --output good.bif
    python3 ${../nix/tools/versal-r5-bif.py} --check good.bif
    sed 's/delay_handoff//' good.bif > missing-delay.bif
    ! python3 ${../nix/tools/versal-r5-bif.py} --check missing-delay.bif >/dev/null 2>&1
    sed 's/core=r5-0/core=a72-0/' good.bif > wrong-core.bif
    ! python3 ${../nix/tools/versal-r5-bif.py} --check wrong-core.bif >/dev/null 2>&1
    ! python3 ${../nix/tools/versal-r5-bif.py} --output unsafe.bif \
      --firmware-elf ../firmware.elf >/dev/null 2>&1
    ! python3 ${../nix/tools/versal-r5-bif.py} --output unsafe.bif \
      --firmware-elf 'firmware image.elf' >/dev/null 2>&1
    ! python3 ${../nix/tools/versal-r5-bif.py} --output unsafe.bif \
      --firmware-elf $'firmware.elf}\nimage { { core=a72-0' >/dev/null 2>&1
    ! python3 ${../nix/tools/versal-r5-bif.py} --output wrong-subsystem.bif \
      --subsystem-id 0x1c000001 >/dev/null 2>&1
    touch $out
  '';

  ${x86Check "r5-boot-package"} =
    assert !mismatchedBootEval.success;
    pkgs.runCommand "r5-boot-package-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
      test -s ${fakeR5Deployment}/bitstreams/cyt_top.pdi
      grep -F 'type=bootimage, file=platform-base.pdi' \
        ${fakeR5Deployment}/composition/deployment.bif >/dev/null
      grep -F 'id = 0x1c000000, name=rpu_subsystem, delay_handoff' \
        ${fakeR5Deployment}/composition/deployment.bif >/dev/null
      grep -F 'core=r5-0, file=firmware.elf' \
        ${fakeR5Deployment}/composition/deployment.bif >/dev/null
      test "$(jq -r .policy.core ${fakeR5Deployment}/metadata/deployment.json)" = r5-0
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

  ${x86Check "board-packages-eval"} =
    assert
      evalReusedV80Synthesis."example-v80-candidate-v80-synth" == evalBoardPackages."example-v80-synth";
    assert !invalidLegacyU280StaticEval.success;
    assert
      evalImportedU280Static."example-imported-u280-static".coyoteStaticCheckpoint == {
        api = "coyote-nix.u280-static-checkpoint/v1";
        failClosed = true;
        board = "u280";
        architecture = "ultrascale_plus";
        part = "xcu280-fsvh2892-2L-e";
        toolVersion = "2023.2";
        sourceStage = toString ../.;
        checkpointSha256 = builtins.concatStringsSep "" (builtins.genList (_: "2") 64);
        coyoteSourceId = builtins.hashString "sha256" (toString ../.);
        fixedRouteNets = 7;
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
    assert
      evalBoardPackages."example-u280-elaboration".coyoteAppElaboration.api
      == "coyote-nix.app-elaboration/v1";
    assert !evalBoardPackages."example-u280-elaboration".coyoteAppElaboration.buildApp;
    assert evalBoardPackages."example-u280-elaboration".coyoteAppElaboration.buildShell;
    assert evalBoardPackages."example-u280-elaboration".coyoteAppElaboration.rtlOnly;
    assert
      builtins.attrNames evalBoardPackages == [
        "example-u280"
        "example-u280-elaboration"
        "example-u280-routed"
        "example-u280-sim"
        "example-u280-static"
        "example-u280-synth"
        "example-v80"
        "example-v80-routed"
        "example-v80-synth"
      ];
    pkgs.runCommand "board-packages-eval" { } ''
      cat > synth-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext evalBoardPackages."example-v80-synth".buildPhase}
      EOF
      cat > routed-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext evalBoardPackages."example-v80-routed".buildPhase}
      EOF
      cat > u280-elaboration-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext evalBoardPackages."example-u280-elaboration".buildPhase}
      EOF
      cat > u280-synth-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext evalBoardPackages."example-u280-synth".buildPhase}
      EOF
      cat > u280-final-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext evalBoardPackages."example-u280".buildPhase}
      EOF
      cat > u280-static-import-build-phase <<'EOF'
      ${builtins.unsafeDiscardStringContext
        evalImportedU280Static."example-imported-u280-static".buildCommand
      }
      EOF
      if grep -F 'IMPLEMENTATION_ROUTE_DIRECTIVE' synth-build-phase; then
        echo 'route-only CMake flags leaked into V80 synthesis' >&2
        exit 1
      fi
      grep -F 'checkpoints/static/static_synthed.dcp' synth-build-phase >/dev/null
      grep -F 'IMPLEMENTATION_ROUTE_DIRECTIVE:STRING=AggressiveExplore' \
        routed-build-phase >/dev/null
      grep -F 'make project' u280-elaboration-build-phase >/dev/null
      grep -F 'coyote-app-elaboration.tcl' u280-elaboration-build-phase >/dev/null
      if grep -E '^[[:space:]]*make (synth|shell|app|bitgen)[[:space:]]*$' \
        u280-elaboration-build-phase >/dev/null; then
        echo 'production U280 elaboration unexpectedly invokes synthesis or implementation' >&2
        exit 1
      fi
      grep -F 'example-u280-elaboration-0.1.0' u280-synth-build-phase >/dev/null
      grep -F 'expected_en_pr="0"' u280-final-build-phase >/dev/null
      grep -F 'generated base.tcl has no canonical cfg(en_pr) assignment' \
        u280-final-build-phase >/dev/null
      grep -F 'import-u280-static-checkpoint.py' u280-static-import-build-phase >/dev/null
      grep -F -- '--fixed-route-nets' u280-static-import-build-phase >/dev/null
      grep -F -- '--reconfigurable-cell inst_shell' u280-static-import-build-phase >/dev/null
      touch $out
    '';

  v80-static-checkpoint-package =
    assert !invalidV80StaticGenerationEval.success;
    pkgs.runCommand "v80-static-checkpoint-package-check" { nativeBuildInputs = [ pkgs.jq ]; } ''
      test -f ${evalV80StaticCheckpoints}/checkpoints/static_synthed_v80_gen5.dcp
      test -f ${evalV80StaticCheckpoints}/checkpoints/static_routed_locked_v80_gen5.dcp
      cmp ${fakeV80StaticBuild}/checkpoints/static/static_synthed.dcp \
        ${evalV80StaticCheckpoints}/checkpoints/static_synthed_v80_gen5.dcp
      cmp ${fakeV80StaticBuild}/checkpoints/static_routed_locked.dcp \
        ${evalV80StaticCheckpoints}/checkpoints/static_routed_locked_v80_gen5.dcp
      test -f ${evalV80StaticCheckpoints}/reports/static.rpt
      jq -e '
        .schemaVersion == 1
        and .board == "v80"
        and .pcieGeneration == 5
        and .synthesizedCheckpoint == "checkpoints/static_synthed_v80_gen5.dcp"
        and .routedCheckpoint == "checkpoints/static_routed_locked_v80_gen5.dcp"
      ' ${evalV80StaticCheckpoints}/metadata/v80-static-checkpoints.json >/dev/null
      touch "$out"
    '';

  region-layout = import ../tests/region-layout.nix { inherit pkgs; };

  initial-configuration-reference =
    pkgs.runCommand "initial-configuration-reference" { nativeBuildInputs = [ pkgs.jq ]; }
      ''
        tool=${../nix/tools/prepare-app-shell-inputs.sh}
        shell="$TMPDIR/v80-shell"
        mkdir -p "$shell/checkpoints/config_0" "$shell/checkpoints" "$shell/metadata"
        printf 'fixture export\n' > "$shell/export.cmake"
        printf 'fixture locked shell\n' > "$shell/checkpoints/shell_routed_locked.dcp"
        printf 'complete implemented configuration\\n' \
          > "$shell/checkpoints/config_0/shell_routed_c0.dcp"
        reference_sha256="$(sha256sum "$shell/checkpoints/config_0/shell_routed_c0.dcp" | cut -d ' ' -f 1)"
        jq -n --arg referenceSha256 "$reference_sha256" '{
          kind: "coyote-shell",
          board: "v80",
          topology: {configurations: 1, regions: 3},
          compatibility: {id: "fixture-shell-id"},
          artifacts: [{
            path: "checkpoints/config_0/shell_routed_c0.dcp",
            sha256: $referenceSha256
          }]
        }' > "$shell/metadata/shell.json"
        printf 'fixture-shell-id\n' > "$shell/metadata/compatibility-id"

        bash "$tool" assemble "$shell" "$TMPDIR/assembled"
        cmp "$shell/checkpoints/config_0/shell_routed_c0.dcp" \
          "$TMPDIR/assembled/checkpoints/config_0/shell_routed_c0.dcp"
        jq -e --arg sha256 "$reference_sha256" '
          .required == true
          and .checkpoint.path == "checkpoints/config_0/shell_routed_c0.dcp"
          and .checkpoint.sha256 == $sha256
          and .shellCompatibilityId == "fixture-shell-id"
          and (.shellMetadataSha256 | test("^[0-9a-f]{64}$"))
        ' "$TMPDIR/assembled/metadata/initial-configuration-reference.json" >/dev/null

        printf 'replaced reference\n' > "$shell/checkpoints/config_0/shell_routed_c0.dcp"
        if bash "$tool" validate "$shell"; then
          echo 'changed full configuration reference unexpectedly passed validation' >&2
          exit 1
        fi
        rm "$shell/checkpoints/config_0/shell_routed_c0.dcp"
        if bash "$tool" assemble "$shell" "$TMPDIR/missing-reference"; then
          echo 'missing full configuration reference unexpectedly assembled' >&2
          exit 1
        fi

        u280="$TMPDIR/u280-shell"
        mkdir -p "$u280/checkpoints" "$u280/metadata"
        printf 'fixture export\n' > "$u280/export.cmake"
        printf 'fixture locked U280 shell\n' > "$u280/checkpoints/shell_routed_locked.dcp"
        jq -n '{
          kind: "coyote-shell",
          board: "u280",
          compatibility: {id: "fixture-u280-id"},
          artifacts: []
        }' > "$u280/metadata/shell.json"
        printf 'fixture-u280-id\n' > "$u280/metadata/compatibility-id"
        bash "$tool" assemble "$u280" "$TMPDIR/u280-assembled"
        jq -e '.required == false and .checkpoint == null' \
          "$TMPDIR/u280-assembled/metadata/initial-configuration-reference.json" >/dev/null
        touch "$out"
      '';

  v80-static-clock-configuration =
    let
      staticDefaultFlags = evalV80MultiRegionShell.coyoteTwoStage.stages.staticSynthCmakeFlags;
      staticCustomFlags = evalV80MultiRegionCustomClockShell.coyoteTwoStage.stages.staticSynthCmakeFlags;
      cmakeArgs = flags: pkgs.lib.concatMapStringsSep " " pkgs.lib.escapeShellArg flags;
      projectFile = pkgs.writeText "coyote-v80-clock-probe-CMakeLists.txt" ''
        cmake_minimum_required(VERSION 3.16)
        set(CYT_DIR "$ENV{COYOTE_ROOT}")
        list(APPEND CMAKE_MODULE_PATH "''${CYT_DIR}/cmake")
        find_package(CoyoteHW REQUIRED)
        project(coyote_v80_clock_probe NONE)
        validation_checks_hw()
        file(WRITE "''${CMAKE_BINARY_DIR}/effective-sclk.txt" "''${SCLK_F}")
      '';
      project = pkgs.runCommand "coyote-v80-clock-probe-project" { } ''
        mkdir -p "$out"
        cp ${projectFile} "$out/CMakeLists.txt"
      '';
      configure =
        {
          name,
          expected,
          flags,
        }:
        ''
          COYOTE_ROOT=${coyote} ${pkgs.cmake}/bin/cmake \
            -S ${project} -B "$TMPDIR/${name}" \
            -DFDEV_NAME:STRING=v80 \
            -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=1 \
            -DEN_PR:STRING=1 -DEN_SHELL_PBLOCK:STRING=0 \
            -DN_CONFIG:STRING=1 -DN_REGIONS:STRING=3 \
            -DPCIE_GEN:STRING=4 ${flags}
          test "$(<"$TMPDIR/${name}/effective-sclk.txt")" = ${pkgs.lib.escapeShellArg expected}
        '';
    in
    pkgs.runCommand "v80-static-clock-configuration" { nativeBuildInputs = [ pkgs.cmake ]; } ''
      mkdir -p "$TMPDIR/fake-vivado/bin"
      touch "$TMPDIR/fake-vivado/bin/vivado"
      chmod +x "$TMPDIR/fake-vivado/bin/vivado"
      export XILINX_VIVADO="$TMPDIR/fake-vivado"
      ${configure {
        name = "default";
        expected = "333";
        flags = "";
      }}
      ${configure {
        name = "coerced-250";
        expected = "333";
        flags = "-DSCLK_F:STRING=250";
      }}
      ${configure {
        name = "custom-375";
        expected = "375";
        flags = "-DSCLK_F:STRING=375";
      }}
      COYOTE_ROOT=${coyote} ${pkgs.cmake}/bin/cmake \
        -S ${project} -B "$TMPDIR/static-333" ${cmakeArgs staticDefaultFlags}
      test "$(<"$TMPDIR/static-333/effective-sclk.txt")" = \
        ${evalV80MultiRegionShell.coyoteTwoStage.shellClockFrequencyMHz}
      COYOTE_ROOT=${coyote} ${pkgs.cmake}/bin/cmake \
        -S ${project} -B "$TMPDIR/static-375" ${cmakeArgs staticCustomFlags}
      test "$(<"$TMPDIR/static-375/effective-sclk.txt")" = \
        ${evalV80MultiRegionCustomClockShell.coyoteTwoStage.shellClockFrequencyMHz}
      touch "$out"
    '';

  region-checkpoint-copy = pkgs.runCommand "region-checkpoint-copy" { } ''
    helper=${../nix/tools/copy-config-region-checkpoints.sh}
    source="$TMPDIR/source"
    destination="$TMPDIR/destination"
    mkdir -p "$source"
    for region in 0 1 2; do
      printf 'distinct-region-%s\n' "$region" > "$source/user_synthed_c0_$region.dcp"
    done
    bash "$helper" "$source" "$destination" 3
    for region in 0 1 2; do
      test "$(<"$destination/user_synthed_c0_$region.dcp")" = "distinct-region-$region"
    done

    mkdir -p "$TMPDIR/default-source"
    printf 'default-region\n' > "$TMPDIR/default-source/user_synthed_c0_0.dcp"
    bash "$helper" "$TMPDIR/default-source" "$TMPDIR/default-destination" 1
    test "$(<"$TMPDIR/default-destination/user_synthed_c0_0.dcp")" = default-region
    test "$(find "$TMPDIR/default-destination" -type f | wc -l)" -eq 1

    rm "$source/user_synthed_c0_1.dcp"
    if bash "$helper" "$source" "$TMPDIR/missing-destination" 3; then
      echo 'missing region-1 checkpoint unexpectedly copied' >&2
      exit 1
    fi
    touch "$out"
  '';

  ${x86Check "two-stage-packages-eval"} =
    assert !evalV80App.coyoteTwoStage.elaboration.enabled;
    assert evalV80ElaboratedApp.coyoteTwoStage.elaboration.enabled;
    assert evalV80ElaboratedApp.coyoteTwoStage.elaboration.canonicalBuildDependency;
    assert !evalV80ElaboratedApp.coyoteTwoStage.stages.elaboration.coyoteAppElaboration.rtlOnly;
    assert
      evalV80ElaboratedApp.coyoteTwoStage.stages.elaboration.coyoteAppElaboration.synthesizeBlockDesigns;
    assert coyoteNixLib ? mkCoyoteShellPackage;
    assert coyoteNixLib ? mkCoyoteV80StaticCheckpointPackage;
    assert coyoteNixLib ? mkCoyoteSourceChecks;
    assert coyoteNixLib ? mkCoyoteAppPackage;
    assert !invalidSynthesisAnalysisEval.success;
    assert !invalidTimingOracleEval.success;
    assert evalU280Shell.coyoteTwoStage.kind == "shell";
    assert
      evalU280Shell.coyoteTwoStage.stageNames == [
        "synth"
        "routed"
        "dynamic"
        "bitgen"
      ];
    assert evalU280Shell.coyoteTwoStage.stages ? routed;
    assert evalU280Shell.coyoteTwoStage.stages ? synthesisAnalysisRaw;
    assert evalU280Shell.coyoteTwoStage.stages ? synthesisAnalysis;
    assert evalU280Shell.coyoteTwoStage.stages ? synthesisGate;
    assert !evalU280Shell.coyoteTwoStage.synthesisAnalysis.canonicalBuildDependency;
    assert evalU280Shell.coyoteTwoStage.synthesisAnalysis.policy.enable;
    assert evalU280Shell.coyoteTwoStage.synthesisAnalysis.policy.enforce;
    assert evalU280Shell.coyoteTwoStage.synthesisAnalysis.policy.rejectSetupWnsBelow == 0.0;
    assert evalU280Shell.coyoteTwoStage.synthesisAnalysis.policy.passSetupWnsAtLeast == 0.5;
    assert evalU280Shell.coyoteTwoStage.stages ? timingOracle;
    assert evalU280Shell.coyoteTwoStage.stages ? timingGate;
    assert !evalU280Shell.coyoteTwoStage.timingOracle.canonicalBuildDependency;
    assert evalU280Shell.coyoteTwoStage.timingOracle.policy.enforce;
    assert evalU280Shell.coyoteTwoStage.timingOracle.policy.rejectRqaBelow == 3;
    assert evalU280Shell.coyoteTwoStage.enShellPblock;
    assert !evalU280Shell.coyoteTwoStage.physical.strict;
    assert evalU280Shell.coyoteTwoStage.implementation.enforceTiming;
    assert evalU280Shell.coyoteTwoStage.implementation.timingPolicy == "enforce";
    assert evalU280Shell.coyoteTwoStage.physical.combineOptPlace;
    assert evalU280Shell.coyoteTwoStage.physical.units ? shell;
    assert evalU280Shell.coyoteTwoStage.physical.units.shell ? link;
    assert evalU280Shell.coyoteTwoStage.physical.units.shell.opt == null;
    assert evalU280Shell.coyoteTwoStage.physical.units.shell ? place;
    assert evalU280Shell.coyoteTwoStage.physical.units.shell ? route;
    assert evalU280Shell.coyoteTwoStage.physical.units.shell ? validate;
    assert evalU280Shell.coyoteTwoStage.physical.units ? config_0;
    assert evalU280Shell.coyoteTwoStage.physical.units.config_0 ? finalize;
    assert
      evalV80MultiRegionShell.coyoteTwoStage.topology == {
        configurations = 1;
        regions = 3;
      };
    assert builtins.elem "-DN_REGIONS:STRING=3" evalV80MultiRegionShell.coyoteTwoStage.shellCmakeFlags;
    assert evalV80MultiRegionShell.coyoteTwoStage.stages.staticSynth != null;
    # The A72 lives in the static, so a region shell's generated static
    # must be synthesized with it.
    assert builtins.elem "-DEN_APU:STRING=1"
      evalV80MultiRegionApuShell.coyoteTwoStage.stages.staticSynthCmakeFlags;
    assert evalV80MultiRegionExternalStaticShell.coyoteTwoStage.stages.staticSynth == null;
    assert evalV80Shell.coyoteTwoStage.stages.staticSynth == null;
    assert evalV80MultiRegionShell.coyoteTwoStage.shellClockFrequencyMHz == "333";
    assert
      evalV80MultiRegionShell.coyoteTwoStage.staticCheckpointClockFrequencyMHz
      == evalV80MultiRegionShell.coyoteTwoStage.shellClockFrequencyMHz;
    assert evalV80MultiRegionDefaultClockShell.coyoteTwoStage.shellClockFrequencyMHz == "333";
    assert
      evalV80MultiRegionDefaultClockShell.coyoteTwoStage.staticCheckpointClockFrequencyMHz
      == evalV80MultiRegionDefaultClockShell.coyoteTwoStage.shellClockFrequencyMHz;
    assert evalV80MultiRegionCustomClockShell.coyoteTwoStage.shellClockFrequencyMHz == "375";
    assert
      evalV80MultiRegionCustomClockShell.coyoteTwoStage.staticCheckpointClockFrequencyMHz
      == evalV80MultiRegionCustomClockShell.coyoteTwoStage.shellClockFrequencyMHz;
    assert
      evalV80MultiRegionShell.coyoteTwoStage.expectedBitstreams == [
        "cyt_top.pdi"
        "config_0/vfpga_c0_0.pdi"
        "config_0/vfpga_c0_1.pdi"
        "config_0/vfpga_c0_2.pdi"
      ];
    assert evalV80MultiRegionExternalStaticShell.coyoteTwoStage.staticPath == "/site/static/v80-gen5";
    assert
      evalV80MultiRegionExternalStaticShell.coyoteTwoStage.staticCheckpoint
      == "/site/static/v80-gen5/static_synthed_v80_gen5.dcp";
    assert evalV80ShellRetuned.coyoteTwoStage.staticPath == "/nonexistent/external-static-marker";
    assert
      evalV80ShellRetuned.coyoteTwoStage.staticCheckpoint
      == "/nonexistent/external-static-marker/static_synthed_v80_gen4.dcp";
    assert evalV80MaxRegionShell.coyoteTwoStage.topology.regions == 15;
    assert builtins.length evalV80MaxRegionShell.coyoteTwoStage.expectedBitstreams == 16;
    assert builtins.elem "config_0/vfpga_c0_14.pdi"
      evalV80MaxRegionShell.coyoteTwoStage.expectedBitstreams;
    assert
      evalV80MultiRegionApp.coyoteTwoStage.topology == {
        configurations = 1;
        regions = 3;
      };
    assert
      evalV80MultiRegionApp.coyoteTwoStage.expectedBitstreams == [
        "config_0/vfpga_c0_0.pdi"
        "config_0/vfpga_c0_1.pdi"
        "config_0/vfpga_c0_2.pdi"
      ];
    assert !invalidV80TopologyEval.success;
    assert !invalidV80RegionLimitEval.success;
    assert !invalidU280MultiRegionEval.success;
    assert !invalidV80ShellRegionFlagEval.success;
    assert !invalidV80AppRegionFlagEval.success;
    assert !invalidV80AppTopologyEval.success;
    assert
      evalV80RebuildRegionApp.coyoteTwoStage.expectedBitstreams == [
        "config_0/vfpga_c0_2.pdi"
        "config_0/full_image/cyt_top.pdi"
      ];
    assert evalV80RebuildRegionApp.coyoteTwoStage.regions.implemented == [ 2 ];
    assert
      evalV80RebuildRegionApp.coyoteTwoStage.regions.retained == [
        0
        1
      ];
    assert builtins.elem "-DAPP_REBUILD_REGIONS:STRING=2"
      evalV80RebuildRegionApp.coyoteTwoStage.appCmakeFlags;
    assert evalV80MultiRegionApp.coyoteTwoStage.regions.retained == [ ];
    assert builtins.all (result: !result.success) invalidV80RebuildRegionEvals;
    assert evalV80Shell.coyoteTwoStage.kind == "shell";
    assert !evalV80Shell.coyoteTwoStage.implementation.enforceTiming;
    assert evalV80Shell.coyoteTwoStage.implementation.timingPolicy == "warn";
    assert !evalV80Shell.coyoteTwoStage.physical.combineOptPlace;
    assert
      evalV80Shell.coyoteTwoStage.stageNames == [
        "synth"
        "dynamic"
        "bitgen"
      ];
    assert !(evalV80Shell.coyoteTwoStage.stages ? routed);
    assert evalV80Shell.coyoteTwoStage.stages ? synthesisAnalysisRaw;
    assert evalV80Shell.coyoteTwoStage.stages ? synthesisAnalysis;
    assert evalV80Shell.coyoteTwoStage.stages ? synthesisGate;
    assert !evalV80Shell.coyoteTwoStage.synthesisAnalysis.canonicalBuildDependency;
    assert evalV80Shell.coyoteTwoStage.synthesisAnalysis.policy.rejectSetupWnsBelow == -0.25;
    assert evalV80Shell.coyoteTwoStage.synthesisAnalysis.policy.passSetupWnsAtLeast == 0.75;
    assert evalV80Shell.coyoteTwoStage.synthesisAnalysis.policy.maximumLogicLevels == 12;
    assert evalV80Shell.coyoteTwoStage.synthesisAnalysis.policy.maxPaths == 64;
    assert evalV80Shell.coyoteTwoStage.synthesisAnalysis.policy.maxFanoutNets == 32;
    assert
      evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.drvPath
      == evalV80ShellRetuned.coyoteTwoStage.stages.synthesisAnalysisRaw.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.stages.synth.drvPath
      == evalV80ShellRetuned.coyoteTwoStage.stages.synth.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.stages.synthesisAnalysis.drvPath
      != evalV80ShellRetuned.coyoteTwoStage.stages.synthesisAnalysis.drvPath;
    assert evalV80Shell.coyoteTwoStage.stages ? timingOracle;
    assert evalV80Shell.coyoteTwoStage.stages ? timingGate;
    assert !evalV80Shell.coyoteTwoStage.timingOracle.canonicalBuildDependency;
    assert evalV80Shell.coyoteTwoStage.timingOracle.policy.enforce;
    assert evalV80Shell.coyoteTwoStage.timingOracle.policy.rejectRqaBelow == 2;
    assert evalV80Shell.coyoteTwoStage.timingOracle.policy.passRqaAtLeast == 5;
    assert evalV80Shell.coyoteTwoStage.timingOracle.policy.maxPaths == 64;
    assert !evalV80Shell.coyoteTwoStage.enShellPblock;
    assert evalV80Shell.coyoteTwoStage.physical.units ? config_0;
    assert evalV80Shell.coyoteTwoStage.physical.units.config_0 ? finalize;
    assert !(evalV80Shell.coyoteTwoStage.physical.units ? shell);
    assert
      evalV80Shell.coyoteTwoStage.physical.units.config_0.link.drvPath
      == evalV80ShellRouteRetuned.coyoteTwoStage.physical.units.config_0.link.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.physical.units.config_0.opt.drvPath
      == evalV80ShellRouteRetuned.coyoteTwoStage.physical.units.config_0.opt.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.physical.units.config_0.place.drvPath
      == evalV80ShellRouteRetuned.coyoteTwoStage.physical.units.config_0.place.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.physical.units.config_0.route.drvPath
      != evalV80ShellRouteRetuned.coyoteTwoStage.physical.units.config_0.route.drvPath;
    assert
      evalV80Shell.coyoteTwoStage.physical.units.config_0.validate.drvPath
      != evalV80ShellRouteRetuned.coyoteTwoStage.physical.units.config_0.validate.drvPath;
    assert evalU280App.coyoteTwoStage.kind == "app";
    assert
      evalU280App.coyoteTwoStage.stageNames == [
        "elaboration"
        "synth"
        "app-route"
        "bitgen"
      ];
    assert evalU280App.coyoteTwoStage.elaboration.enabled;
    assert evalU280App.coyoteTwoStage.elaboration.canonicalBuildDependency;
    assert
      evalU280App.coyoteTwoStage.stages.elaboration.coyoteAppElaboration.api
      == "coyote-nix.app-elaboration/v1";
    assert evalU280App.coyoteTwoStage.stages.elaboration.coyoteAppElaboration.rtlOnly;
    assert evalU280App.coyoteTwoStage.physical.linkIntegrity.api == "coyote-nix.app-link-integrity/v1";
    assert evalU280App.coyoteTwoStage.physical.linkIntegrity.failClosed;
    assert evalU280App.coyoteTwoStage.physical.combineOptPlace;
    assert evalU280App.coyoteTwoStage.physical.stages.opt == null;
    assert evalU280App.coyoteTwoStage.shellPath == toString evalU280Shell;
    assert !evalU280App.coyoteTwoStage.implementation.enforceTiming;
    assert evalU280App.coyoteTwoStage.implementation.timingPolicy == "warn";
    assert builtins.elem "-DBUILD_APP:STRING=1" evalU280App.coyoteTwoStage.appCmakeFlags;
    assert builtins.elem "-DSHELL_PATH=${evalU280Shell}" evalU280App.coyoteTwoStage.appCmakeFlags;
    assert evalV80App.coyoteTwoStage.kind == "app";
    assert evalV80App.coyoteTwoStage.physical.initialConfigurationReference.required;
    assert
      evalV80App.coyoteTwoStage.physical.initialConfigurationReference.checkpoint
      == "checkpoints/config_0/shell_routed_c0.dcp";
    assert !evalU280App.coyoteTwoStage.physical.initialConfigurationReference.required;
    assert evalU280App.coyoteTwoStage.physical.initialConfigurationReference.checkpoint == null;
    assert
      evalV80App.coyoteTwoStage.stageNames == [
        "synth"
        "app-route"
        "bitgen"
      ];
    assert !evalV80App.coyoteTwoStage.elaboration.enabled;
    assert !evalV80App.coyoteTwoStage.elaboration.canonicalBuildDependency;
    assert evalV80App.coyoteTwoStage.stages.elaboration == null;
    assert !evalV80App.coyoteTwoStage.physical.combineOptPlace;
    assert evalV80App.coyoteTwoStage.shellPath == toString evalV80Shell;
    assert builtins.elem "-DEN_SHELL_PBLOCK:STRING=0" evalV80App.coyoteTwoStage.appCmakeFlags;
    assert !evalV80App.coyoteTwoStage.physical.strict;
    assert
      evalV80App.coyoteTwoStage.physical.linkIntegrity.partitionPinManifest
      == "reports/config_0/app_link_partition_pins_c0.json";
    assert
      evalV80App.coyoteTwoStage.physical.linkIntegrity.summary
      == "reports/config_0/app_link_integrity_c0.json";
    assert evalV80App.coyoteTwoStage.stages ? implementationInputs;
    assert evalV80App.coyoteTwoStage.stages ? link;
    assert evalV80App.coyoteTwoStage.stages ? opt;
    assert evalV80App.coyoteTwoStage.stages ? place;
    assert evalV80App.coyoteTwoStage.stages ? route;
    assert evalV80App.coyoteTwoStage.stages ? validate;
    assert
      evalV80App.coyoteTwoStage.stages.routed.drvPath
      == evalV80App.coyoteTwoStage.stages.validationGate.drvPath;
    assert
      evalV80App.coyoteTwoStage.stages.link.drvPath
      == evalV80AppRetuned.coyoteTwoStage.stages.link.drvPath;
    assert
      evalV80App.coyoteTwoStage.stages.opt.drvPath == evalV80AppRetuned.coyoteTwoStage.stages.opt.drvPath;
    assert
      evalV80App.coyoteTwoStage.stages.place.drvPath
      == evalV80AppRetuned.coyoteTwoStage.stages.place.drvPath;
    assert
      evalV80App.coyoteTwoStage.stages.route.drvPath
      != evalV80AppRetuned.coyoteTwoStage.stages.route.drvPath;
    assert
      evalV80App.coyoteTwoStage.stages.validate.drvPath
      != evalV80AppRetuned.coyoteTwoStage.stages.validate.drvPath;
    assert !invalidUnboundedPortfolioEval.success;
    assert !invalidRouteSelectionEval.success;
    assert
      evalV80AppPortfolio.coyoteTwoStage.physical.placementPortfolio.api
      == "coyote-nix.placement-portfolio/v1";
    assert evalV80AppPortfolio.coyoteTwoStage.physical.placementPortfolio.explicitRouteSelection;
    assert
      evalV80AppPortfolio.coyoteTwoStage.physical.placementPortfolio.routeCandidates == [ "balanced" ];
    assert
      builtins.attrNames evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates == [
        "balanced"
        "spread"
      ];
    assert evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.balanced.route != null;
    assert evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.balanced.validate != null;
    assert evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.spread.route == null;
    assert evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.spread.validate == null;
    assert
      evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.balanced.place.drvPath
      != evalV80AppPortfolio.coyoteTwoStage.stages.placementCandidates.spread.place.drvPath;
    assert evalV80AppPortfolio.coyoteTwoStage.stages.placementRecommendation != null;
    assert !mismatchedAppBoardEval.success;
    pkgs.runCommand "two-stage-packages-eval" { } ''
      touch $out
    '';

  two-stage-contract-unit =
    pkgs.runCommand "two-stage-contract-unit"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        jq -e '
          .u280.shellStages == ["synth", "routed", "dynamic", "bitgen"]
          and .u280.shellPblock == true
          and .u280.shellBitstreams == [
            "cyt_top.bit",
            "shell_top.bin",
            "config_0/vfpga_c0_0.bin"
          ]
          and .u280.appBitstreams == ["config_0/vfpga_c0_0.bin"]
          and .v80.shellStages == ["synth", "dynamic", "bitgen"]
          and .v80.shellPblock == false
          and .v80.shellBitstreams == [
            "cyt_top.pdi",
            "config_0/vfpga_c0_0.pdi"
          ]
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
        mkdir -p fake-bin
        cat > fake-bin/vivado <<'EOF'
        #!${pkgs.bash}/bin/bash
        mkdir -p "$build_dir/bitstreams"
        case "$BITGEN_TEST_MODE" in
          success)
            touch "$build_dir/bitstreams/cyt_top.bit" "$build_dir/bitstreams/complete"
            exit 0
            ;;
          cleanup-failure)
            touch "$build_dir/bitstreams/cyt_top.bit" "$build_dir/bitstreams/complete"
            exit 1
            ;;
          artifact-only)
            touch "$build_dir/bitstreams/cyt_top.bit"
            exit 1
            ;;
          no-marker-success)
            touch "$build_dir/bitstreams/cyt_top.bit"
            exit 0
            ;;
          stale-failure)
            exit 1
            ;;
        esac
        exit 2
        EOF
        chmod +x fake-bin/vivado
        export PATH="$PWD/fake-bin:$PATH"
        run_case() {
          mode="$1"
          build_dir="$TMPDIR/$mode"
          export mode build_dir BITGEN_TEST_MODE="$mode"
          mkdir -p "$build_dir"
          : > "$build_dir/bitgen.tcl"
          bash -c ${pkgs.lib.escapeShellArg bitgenCompletionSnippet}
        }
        run_case success
        jq -e '.exitCode == 0 and .completionMarkerObserved and .anomaly == null' \
          "$TMPDIR/success/metadata/primary-tool.json" >/dev/null
        run_case cleanup-failure
        jq -e '.exitCode == 1 and .completionMarkerObserved and .anomaly == "post-completion-nonzero-exit"' \
          "$TMPDIR/cleanup-failure/metadata/primary-tool.json" >/dev/null
        if run_case artifact-only; then
          echo 'bitgen unexpectedly accepted an artifact without a completion marker' >&2
          exit 1
        fi
        if run_case no-marker-success; then
          echo 'bitgen unexpectedly accepted a successful exit without a completion marker' >&2
          exit 1
        fi
        mkdir -p "$TMPDIR/stale-failure/bitstreams"
        touch "$TMPDIR/stale-failure/bitstreams/cyt_top.bit" \
          "$TMPDIR/stale-failure/bitstreams/complete"
        if run_case stale-failure; then
          echo 'bitgen unexpectedly accepted stale artifacts and completion marker' >&2
          exit 1
        fi
        touch "$out"
      '';

  implementation-gate-policy = import ../tests/implementation-gate-policy.nix { inherit pkgs; };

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
        bash ${../tests/app-link-integrity-policy.sh} ${../nix/tools/check-app-link-integrity.sh}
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
        bash ${../tests/app-retained-regions-policy.sh} ${../nix/tools/check-app-retained-regions.sh}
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
        bash ${../tests/placement-diagnosis.sh} \
          ${../nix/tools/coyote-placement-diagnosis.py}
        touch "$out"
      '';

  stage-execution-evidence =
    pkgs.runCommand "stage-execution-evidence-contract"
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
        ];
      }
      ''
        export FDEV_NAME=fixture
        export COYOTE_NIX_HW_CORES=3
        export COYOTE_NIX_TIME=${pkgs.time}/bin/time
        export COYOTE_NIX_CHECK_TIMING_LOG=0
        export COYOTE_NIX_XILINX_SHARE_ROOT="$TMPDIR/xilinx"
        export COYOTE_NIX_XILINX_VERSION=fixture
        bash ${../tests/stage-execution-evidence.sh} \
          ${evalTools.coyoteStageRunner}
        touch "$out"
      '';

  timing-policy-propagation =
    pkgs.runCommand "timing-policy-propagation-contract"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.cmake
          pkgs.coreutils
          pkgs.findutils
          pkgs.gawk
          pkgs.gnugrep
          pkgs.gnused
          pkgs.jq
          pkgs.tcl
          pkgs.time
        ];
      }
      ''
        export FDEV_NAME=fixture
        export COYOTE_NIX_HW_CORES=3
        export COYOTE_NIX_TIME=${pkgs.time}/bin/time
        export COYOTE_NIX_CHECK_TIMING_LOG=0
        export COYOTE_NIX_XILINX_SHARE_ROOT="$TMPDIR/xilinx"
        export COYOTE_NIX_XILINX_VERSION=fixture
        bash ${../tests/timing-policy-propagation.sh} \
          ${evalTools.coyoteStageRunner}
        touch "$out"
      '';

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

  ${x86Check "two-stage-generated-shell-syntax"} =
    pkgs.runCommand "two-stage-generated-shell-syntax" { }
      ''
        ${pkgs.lib.concatMapStringsSep "\n" (script: ''
          ${pkgs.bash}/bin/bash -n ${script}
        '') twoStagePhaseScripts}
        grep -F 'make synthesis_analysis' \
          ${phaseScript "v80-analysis-contract.sh" evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.buildPhase} >/dev/null
        if grep -F '/nonexistent/external-static-marker' \
          ${phaseScript "v80-analysis-static-independence.sh" evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.buildPhase} >/dev/null; then
          echo 'raw synthesis analysis unexpectedly depends on the external static checkpoint' >&2
          exit 1
        fi
        if grep -E '^[[:space:]]*make (synth|timing_oracle|app|bitgen)[[:space:]]*$' \
          ${phaseScript "v80-analysis-no-implementation.sh" evalV80Shell.coyoteTwoStage.stages.synthesisAnalysisRaw.buildPhase} >/dev/null; then
          echo 'raw synthesis analysis unexpectedly invokes a later build stage' >&2
          exit 1
        fi
        grep -F 'resident-shell-synth' \
          ${phaseScript "v80-synth-reuse-contract.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null
        if grep -F 'synthesis-analysis-raw' \
          ${phaseScript "v80-synth-diagnostic-independence.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null; then
          echo 'canonical shell synthesis unexpectedly depends on synthesized-shell analysis' >&2
          exit 1
        fi
        grep -F 'cp -a ' \
          ${phaseScript "v80-synth-preserve-checkpoint-times.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null
        grep -F '.imported-stage-timestamp' \
          ${phaseScript "v80-synth-normalize-checkpoint-times.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null
        if grep -F 'example-v80-shell-synthesis-analysis-gate' \
          ${phaseScript "v80-synth-policy-independence.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null; then
          echo 'shell synthesis unexpectedly depends on synthesis classification policy' >&2
          exit 1
        fi
        if grep -F 'synthesis-analysis-gate' \
          ${phaseScript "v80-oracle-advisory-contract.sh" evalV80Shell.coyoteTwoStage.stages.timingOracle.buildPhase} >/dev/null; then
          echo 'timing oracle unexpectedly depends on synthesized-shell classification' >&2
          exit 1
        fi
        test -x ${pkgs.python3}/bin/python3
        u280_rqa_script=${phaseScript "u280-physical-rqa-safety.sh" evalU280Shell.coyoteTwoStage.physical.units.shell.place.buildPhase}
        grep -F 'chmod u+w "$build_dir/base.tcl" "$build_dir/physical_stage.tcl"' "$u280_rqa_script" >/dev/null
        grep -F 'patch-u280-vivado-2023.2-physical-stage.py' "$u280_rqa_script" >/dev/null
        mkdir generated-rqa-test
        cat > generated-rqa-test/base.tcl <<'EOF'
            set congestion_path "$report_dir/_congestion.rpt"
            set complexity_path "$report_dir/_complexity.rpt"
            set logic_levels_path "$report_dir/_logic_levels.rpt"
            set high_fanout_path "$report_dir/_high_fanout.rpt"
            set output_path "$report_dir/_diagnosis.json"
            set prefix "shell_"
            if {$phase in {opt place}} {
                set utilization_path "$report_dir/_utilization.rpt"
                set timing_path "$report_dir/_timing_summary.rpt"
                set rqa_report "$report_dir/_qor_assessment.rpt"
                report_qor_assessment
            }
            set unrouted ""
            set route_report "$report_dir/_route_status.rpt"
            if {$phase in {route validate}} {
            } elseif {$phase in {opt place}} {
            }
        EOF
        cat > generated-rqa-test/physical_stage.tcl <<'EOF'
            set phase "place"
            open_checkpoint $input_dcp
            switch -- $phase {
                opt {
                    set directive "project"
                    if {$directive ne ""} { opt_design -directive $directive } else { opt_design }
                }
                place {
                    if {$place_directive ne ""} { place_design -directive $place_directive } else { place_design }
                }
                route {
                }
            }
            if {$incremental_mode eq "reference" && $phase in {place route}} {
                report_incremental_reuse
            }
            write_implementation_observations
            write_checkpoint -force $output_dcp
            close_project
        EOF
        chmod a-w generated-rqa-test/base.tcl generated-rqa-test/physical_stage.tcl
        chmod u+w generated-rqa-test/base.tcl generated-rqa-test/physical_stage.tcl
        ${pkgs.python3}/bin/python3 \
          ${../nix/tools/patch-u280-vivado-2023.2-physical-stage.py} \
          generated-rqa-test/base.tcl generated-rqa-test/physical_stage.tcl
        grep -F 'set prefix "shell_''${phase}"' generated-rqa-test/base.tcl >/dev/null
        grep -F 'if {0 && $phase in {opt place}} {' generated-rqa-test/base.tcl >/dev/null
        grep -F '"$report_dir/''${prefix}_timing_summary''${report_suffix}.rpt"' generated-rqa-test/base.tcl >/dev/null
        grep -F 'QoR Assessment unavailable: disabled for U280 under Vivado 2023.2' generated-rqa-test/base.tcl >/dev/null
        if grep -F '$report_dir/_' generated-rqa-test/base.tcl >/dev/null; then
          echo 'U280 physical report path lost its Tcl runtime prefix during CMake configuration' >&2
          exit 1
        fi
        mkdir generated-current-rqa-test
        cat > generated-current-rqa-test/base.tcl <<'EOF'
            set output_path [file join $report_dir [format "%s_diagnosis%s.json" $prefix $report_suffix]]
            if {$phase eq "validate"} {
                set prefix "shell"
            } else {
                set prefix [format "shell_%s" $phase]
            }
            set timing_path [file join $report_dir [format "%s_timing_summary%s.rpt" $prefix $report_suffix]]
            if {$phase in {opt place}} {
                set rqa_report [file join $report_dir [format "%s_qor_assessment%s.rpt" $prefix $report_suffix]]
                report_qor_assessment
            }
            set unrouted ""
        EOF
        cp generated-rqa-test/physical_stage.tcl generated-current-rqa-test/physical_stage.tcl
        ${pkgs.python3}/bin/python3 \
          ${../nix/tools/patch-u280-vivado-2023.2-physical-stage.py} \
          generated-current-rqa-test/base.tcl generated-current-rqa-test/physical_stage.tcl
        grep -F 'if {0 && $phase in {opt place}} {' generated-current-rqa-test/base.tcl >/dev/null
        grep -F 'QoR Assessment unavailable: disabled for U280 under Vivado 2023.2' \
          generated-current-rqa-test/base.tcl >/dev/null
        awk '/^        place \{/ { copying = 1 } /^        route \{/ { copying = 0 } copying { print }' \
          generated-rqa-test/physical_stage.tcl > generated-rqa-test/place-case.tcl
        grep -F 'opt_design -directive $directive' generated-rqa-test/place-case.tcl >/dev/null
        test "$(grep -n 'write_checkpoint -force' generated-rqa-test/physical_stage.tcl | cut -d: -f1)" -lt \
          "$(grep -n 'write_implementation_observations' generated-rqa-test/physical_stage.tcl | cut -d: -f1)"
        if grep -F 'if {0 && $phase in {opt place}} {' \
          ${phaseScript "v80-physical-rqa-availability.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.opt.buildPhase} >/dev/null; then
          echo 'physical QoR Assessment was unexpectedly disabled for V80' >&2
          exit 1
        fi
        for script in \
          ${phaseScript "u280-physical-diagnostic-independence.sh" evalU280Shell.coyoteTwoStage.physical.units.shell.link.buildPhase} \
          ${phaseScript "v80-physical-diagnostic-independence.sh" evalV80Shell.coyoteTwoStage.physical.units.config_0.link.buildPhase}; do
          if grep -E '(synthesis-analysis|timing-oracle)-gate' "$script" >/dev/null; then
            echo "canonical implementation unexpectedly depends on a predictive diagnostic: $script" >&2
            exit 1
          fi
        done
        if grep -F '/nonexistent/external-static-marker' \
          ${phaseScript "v80-synth-static-independence.sh" evalV80Shell.coyoteTwoStage.stages.synth.buildPhase} >/dev/null; then
          echo 'shell synthesis unexpectedly depends on the external static checkpoint' >&2
          exit 1
        fi
        grep -F '/nonexistent/external-static-marker' \
          ${phaseScript "v80-oracle-static-contract.sh" evalV80Shell.coyoteTwoStage.stages.timingOracle.buildPhase} >/dev/null
        grep -F '.postPlace != null' \
          ${phaseScript "v80-oracle-placement-artifact-contract.sh" evalV80Shell.coyoteTwoStage.stages.timingOracle.installPhase} >/dev/null
        grep -F 'bitstreams/complete' \
          ${phaseScript "v80-shell-bitgen-completion-contract.sh" evalV80Shell.buildPhase} >/dev/null
        u280_elaboration_script=${phaseScript "u280-app-elaboration-command.sh" evalU280App.coyoteTwoStage.stages.elaboration.buildPhase}
        grep -F 'make project' "$u280_elaboration_script" >/dev/null
        grep -F 'coyote-app-elaboration.tcl' "$u280_elaboration_script" >/dev/null
        if grep -E '^[[:space:]]*make (synth|app|bitgen)[[:space:]]*$' "$u280_elaboration_script" >/dev/null; then
          echo 'U280 RTL elaboration unexpectedly invokes synthesis or implementation' >&2
          exit 1
        fi
        grep -F 'example-u280-app-elaboration-0.1.0' \
          ${phaseScript "u280-app-elaboration-gate-dependency.sh" evalU280App.coyoteTwoStage.stages.synth.buildPhase} >/dev/null
        grep -F 'bitstreams/complete' \
          ${phaseScript "u280-app-bitgen-completion-contract.sh" evalU280App.buildPhase} >/dev/null
        grep -F 'IMPLEMENTATION_TELEMETRY_PATH' \
          ${phaseScript "v80-route-telemetry-contract.sh" evalV80Shell.coyoteTwoStage.stages.route.buildPhase} >/dev/null
        grep -F 'reports/config_0/shell_route_physical_c0.json' \
          ${phaseScript "v80-route-report-layout.sh" evalV80Shell.coyoteTwoStage.stages.route.buildPhase} >/dev/null
        grep -F 'metadata/primary-tool.json' \
          ${phaseScript "v80-image-primary-tool-contract.sh" evalV80Shell.installPhase} >/dev/null
        grep -F 'metadata/execution.json' \
          ${phaseScript "v80-route-execution-contract.sh" evalV80Shell.coyoteTwoStage.stages.route.installPhase} >/dev/null
        for script in \
          ${phaseScript "u280-app-link-evidence-install.sh" evalU280App.coyoteTwoStage.stages.link.installPhase} \
          ${phaseScript "v80-app-link-evidence-install.sh" evalV80App.coyoteTwoStage.stages.link.installPhase}; do
          # Link integrity reports are checked by the policy-aware helper.
          grep -F 'app_link_integrity_c0.json' "$script" >/dev/null
          grep -F 'check-app-link-integrity.sh' "$script" >/dev/null
        done
        grep -F '.shell.routedLockedCheckpointSha256 == $checkpoint' \
          ${../nix/tools/check-app-link-integrity.sh} >/dev/null
        grep -F 'require_pr_verify == 1' \
          ${../nix/tools/check-app-link-integrity.sh} >/dev/null
        grep -F '.protectedStatic.routing.identical' \
          ${../nix/tools/check-app-link-integrity.sh} >/dev/null
        grep -F '${builtins.unsafeDiscardStringContext (toString evalU280App.coyoteTwoStage.stages.link)}/reports/config_0/. "$build_dir/reports/config_0/"' \
          ${phaseScript "u280-app-final-link-evidence.sh" evalU280App.buildPhase} >/dev/null
        grep -F '${builtins.unsafeDiscardStringContext (toString evalV80App.coyoteTwoStage.stages.link)}/reports/config_0/. "$build_dir/reports/config_0/"' \
          ${phaseScript "v80-app-final-link-evidence.sh" evalV80App.buildPhase} >/dev/null
        touch $out
      '';

  formatting = treefmtEval.config.build.check self;
}
