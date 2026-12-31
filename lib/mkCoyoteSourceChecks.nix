{
  pkgs,
  coyoteRoot,
}:

let
  python = pkgs.python3.withPackages (ps: [ ps.jinja2 ]);
  # Coyote sources that generate the QDMA C2H CRC in every V80 static (the
  # CPM5 checks it with the Gen4x16 controller as well as the Gen5x8 one).
  # Older sources generate it for Gen5 statics only.
  v80C2hCrcAllGenerations = builtins.pathExists "${coyoteRoot}/tests/v80_c2h_crc/check.py";
  fakeXilinxTools = pkgs.runCommand "coyote-source-check-fake-xilinx-tools" { } ''
    mkdir -p "$out/bin"
    for tool in vivado xsc vitis_hls; do
      cat > "$out/bin/$tool" <<'EOF'
    #!${pkgs.runtimeShell}
    exit 0
    EOF
      chmod +x "$out/bin/$tool"
    done
  '';

  appLinkIntegrityContract =
    pkgs.runCommand "coyote-app-link-integrity-contract"
      {
        nativeBuildInputs = [
          pkgs.coreutils
          pkgs.jq
          pkgs.tcl
        ];
      }
      ''
        set -euo pipefail
        tclsh ${coyoteRoot}/tests/app_link_integrity/template_contract.tcl \
          ${coyoteRoot}/scripts/dyn/app_link_integrity.tcl \
          ${coyoteRoot}/scripts/dyn/flow_app_link.tcl.in \
          ${coyoteRoot}/cmake/FindCoyoteHW.cmake \
          ${coyoteRoot}/tests/app_link_integrity/fixtures/u280.tcl \
          ${coyoteRoot}/tests/app_link_integrity/fixtures/v80.tcl
        touch "$out"
      '';

  hlsToolSelectionContract =
    let
      fakeVivado = pkgs.writeShellScriptBin "vivado" ''
        exit 0
      '';
      fakeVitisHls = pkgs.writeShellScriptBin "vitis_hls" ''
        exit 0
      '';
    in
    pkgs.runCommand "coyote-hls-tool-selection-contract"
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          fakeVivado
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/resident_service_control

        configure_fixture() {
          source_dir="$1"
          build_dir="$2"
          cmake -S "$source_dir" -B "$build_dir" \
            -DCYT_DIR=${coyoteRoot} \
            -DFDEV_NAME:STRING=u280 \
            -DBUILD_APP:STRING=0 \
            -DBUILD_STATIC:STRING=0 \
            -DBUILD_SHELL:STRING=1 \
            -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints
        }

        rtl_build="$TMPDIR/rtl-only"
        configure_fixture "$fixture" "$rtl_build"
        if grep -F 'vitis_hls' "$rtl_build/CMakeFiles/project.dir/build.make" >/dev/null; then
          echo 'RTL-only project generation unexpectedly requested Vitis HLS' >&2
          exit 1
        fi
        grep -Eq '^set cfg\(vitis_hls\)[[:space:]]+0$' "$rtl_build/base.tcl"

        cp -R "$fixture" "$TMPDIR/hls-fixture"
        chmod -R u+w "$TMPDIR/hls-fixture"
        mkdir -p "$TMPDIR/hls-fixture/dummy_app/hls/kernel"
        printf 'void kernel() {}\n' > "$TMPDIR/hls-fixture/dummy_app/hls/kernel/kernel.cpp"

        if configure_fixture "$TMPDIR/hls-fixture" "$TMPDIR/hls-missing" \
            >"$TMPDIR/hls-missing.log" 2>&1; then
          echo 'HLS application unexpectedly configured without Vitis HLS' >&2
          exit 1
        fi
        grep -F 'Vitis HLS not found' "$TMPDIR/hls-missing.log" >/dev/null

        PATH=${fakeVitisHls}/bin:$PATH \
          configure_fixture "$TMPDIR/hls-fixture" "$TMPDIR/hls-present"
        grep -F '${fakeVitisHls}/bin/vitis_hls' \
          "$TMPDIR/hls-present/CMakeFiles/project.dir/build.make" >/dev/null
        grep -Eq '^set cfg\(vitis_hls\)[[:space:]]+1$' \
          "$TMPDIR/hls-present/base.tcl"

        touch "$out"
      '';

  routeValidationContract =
    pkgs.runCommand "coyote-routed-flow-validation-contract"
      {
        nativeBuildInputs = [ pkgs.tcl ];
      }
      ''
        set -euo pipefail
        tclsh ${coyoteRoot}/tests/route_validation/template_contract.tcl \
          ${coyoteRoot}/scripts/base.tcl.in \
          ${coyoteRoot}/scripts/impl/pnr_shell.tcl.in \
          ${coyoteRoot}/scripts/impl/physical_stage.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_app_link.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_dyn_link_ultrascale_plus.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_dyn_link_versal.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_dyn_finalize.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_app.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_dyn_ultrascale_plus.tcl.in \
          ${coyoteRoot}/scripts/dyn/flow_dyn_versal.tcl.in \
          ${coyoteRoot}/scripts/impl/bitgen.tcl.in \
          ${coyoteRoot}/cmake/FindCoyoteHW.cmake
        touch "$out"
      '';

  renderContract =
    pkgs.runCommand "coyote-resident-service-control-render-contract"
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          pkgs.tcl
          python
          fakeXilinxTools
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/resident_service_control

        render_case() {
          name="$1"
          board="$2"
          shift 2
          build="$TMPDIR/$name"
          cmake -S "$fixture" -B "$build" \
            -DCYT_DIR=${coyoteRoot} \
            -DFDEV_NAME:STRING="$board" \
            -DBUILD_APP:STRING=0 \
            -DBUILD_STATIC:STRING=0 \
            -DBUILD_SHELL:STRING=1 \
            -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
            "$@"
          mkdir -p \
            "$build/coyote-resident-service-control-fixture_shell/hdl" \
            "$build/coyote-resident-service-control-fixture_shell/xdc"
          (cd "$build" && ${python}/bin/python write_hdl.py 1 0 0)
        }

        render_static_crc_case() {
          name="$1"
          generation="$2"
          build="$TMPDIR/$name"
          cmake -S "$fixture" -B "$build" \
            -DCYT_DIR=${coyoteRoot} \
            -DFDEV_NAME:STRING=v80 \
            -DPCIE_GEN:STRING="$generation" \
            -DBUILD_APP:STRING=0 \
            -DBUILD_STATIC:STRING=1 \
            -DBUILD_SHELL:STRING=0 \
            -DTEST_ENABLE_SERVICE:BOOL=OFF \
            -DTEST_ENABLE_CONTROL:BOOL=OFF \
            -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints
          mkdir -p "$build/coyote-resident-service-control-fixture_static/hdl/static"
          (cd "$build" && ${python}/bin/python write_hdl.py 0 0 0)
          test -f "$build/coyote-resident-service-control-fixture_static/hdl/static/static_top.sv"
        }

        render_static_crc_case static-crc-gen4 4
        crc_static_hdl=coyote-resident-service-control-fixture_static/hdl/static
        ${pkgs.lib.optionalString v80C2hCrcAllGenerations ''
          grep -F ".GENERATE_CRC(1'b1)" \
            "$TMPDIR/static-crc-gen4/$crc_static_hdl/static_top.sv" >/dev/null
        ''}
        render_static_crc_case static-crc-gen5 5
        grep -F ".GENERATE_CRC(1'b1)" \
          "$TMPDIR/static-crc-gen5/$crc_static_hdl/static_top.sv" >/dev/null

        render_case control-u280 u280 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON \
          -DEN_UCLK:STRING=1
        render_case control-v80 v80 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON
        render_case packet-limit-v80 v80 -DPMTU_HOST:STRING=32768
        for invalid_pmtu in 0 65536 2097152; do
          if cmake -S "$fixture" -B "$TMPDIR/invalid-pmtu-$invalid_pmtu" \
            -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
            -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=1 \
            -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
            -DPMTU_BYTES:STRING="$invalid_pmtu" > "$TMPDIR/pmtu.log" 2>&1; then
            echo "unsupported CPM packet size was accepted: $invalid_pmtu" >&2
            exit 1
          fi
          grep -F 'V80 host-stream PMTU_BYTES must be an integer from 1 to 65535' \
            "$TMPDIR/pmtu.log" >/dev/null
        done
        render_case slot-status-u280 u280 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON \
          -DTEST_ENABLE_SLOT_STATUS:BOOL=ON \
          -DTEST_N_REGIONS:STRING=2
        render_case stream-only-u280 u280 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=OFF
        render_case no-service-v80 v80 \
          -DTEST_ENABLE_SERVICE:BOOL=OFF \
          -DTEST_ENABLE_CONTROL:BOOL=OFF
        immutable_v80="$TMPDIR/immutable-v80"
        render_case immutable-v80 v80 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON \
          -DIMMUTABLE_IMPLEMENTATION_STAGES:BOOL=ON \
          -DIMPLEMENTATION_PHASE:STRING=opt \
          -DIMPLEMENTATION_INPUT_DCP:FILEPATH="$TMPDIR/immutable-v80/checkpoints/input.dcp" \
          -DIMPLEMENTATION_OUTPUT_DCP:FILEPATH="$TMPDIR/immutable-v80/checkpoints/output.dcp" \
          -DIMPLEMENTATION_COMPLETION_PATH:FILEPATH="$immutable_v80/checkpoints/opt_complete" \
          -DIMPLEMENTATION_REPORT_DIR:PATH="$TMPDIR/immutable-v80/reports" \
          -DIMPLEMENTATION_TELEMETRY_PATH:FILEPATH="$TMPDIR/immutable-v80/reports/physical.json"
        cmake --build "$TMPDIR/immutable-v80" --target help \
          > "$TMPDIR/immutable-v80/target-help.txt"
        grep -q '^... physical_stage$' "$TMPDIR/immutable-v80/target-help.txt"
        if grep -Eq '^... (dynamic_link|dynamic_finalize)$' \
          "$TMPDIR/immutable-v80/target-help.txt"; then
          echo 'single physical phase unexpectedly exposes a competing link/finalize producer' >&2
          exit 1
        fi
        if grep -q '^... app$' "$TMPDIR/immutable-v80/target-help.txt"; then
          echo 'immutable build unexpectedly exposes legacy aggregate app target' >&2
          exit 1
        fi
        test -f "$TMPDIR/immutable-v80/physical_stage.tcl"
        grep -F 'set phase "opt"' "$TMPDIR/immutable-v80/physical_stage.tcl" >/dev/null

        if cmake -S "$fixture" -B "$TMPDIR/invalid-immutable-alias" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DIMMUTABLE_IMPLEMENTATION_STAGES:BOOL=ON \
          -DIMPLEMENTATION_PHASE:STRING=route \
          -DIMPLEMENTATION_INPUT_DCP:FILEPATH="$TMPDIR/alias.dcp" \
          -DIMPLEMENTATION_OUTPUT_DCP:FILEPATH="$TMPDIR/alias.dcp" \
          -DIMPLEMENTATION_COMPLETION_PATH:FILEPATH="$TMPDIR/complete" \
          -DIMPLEMENTATION_REPORT_DIR:PATH="$TMPDIR/alias-reports" \
          -DIMPLEMENTATION_TELEMETRY_PATH:FILEPATH="$TMPDIR/alias-reports/physical.json"; then
          echo 'aliased immutable input/output unexpectedly configured' >&2
          exit 1
        fi

        for build in "$TMPDIR/control-u280" "$TMPDIR/control-v80"; do
          grep -q 'axil_address_splitter' \
            "$build/coyote-resident-service-control-fixture_shell/hdl/shell_top.sv"
          grep -q 's_axi_service_ctrl' \
            "$build/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"
          grep -q 's_axi_ctrl(s_axi_service_ctrl)' \
            "$build/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"
          grep -q 'set(EN_EXTERNAL_DYNAMIC_SERVICE_CONTROL 1)' "$build/export.cmake"
          grep -q 'set(EXTERNAL_DYNAMIC_SERVICE_CONTROL_ABI "fixture-control-v1")' \
            "$build/export.cmake"
          grep -q 'set(EXTERNAL_DYNAMIC_SERVICE_CONTROL_BASE 4096)' "$build/export.cmake"
          grep -q 'set(EXTERNAL_DYNAMIC_SERVICE_CONTROL_BYTES 4096)' "$build/export.cmake"
        done

        grep -q 'inst_service_control_ccross' \
          "$TMPDIR/control-u280/coyote-resident-service-control-fixture_shell/hdl/shell_top.sv"
        service_shell_hdl=coyote-resident-service-control-fixture_shell/hdl
        # The slot status sees the user-clock decouple vector, directly or
        # through a registered local copy.
        grep -Eq 's_slot_decoupled\(decouple_(uclk|service)\)' \
          "$TMPDIR/slot-status-u280/$service_shell_hdl/dynamic_top.sv"
        grep -q 'set(EN_EXTERNAL_DYNAMIC_SERVICE_SLOT_STATUS 1)' \
          "$TMPDIR/slot-status-u280/export.cmake"
        grep -q 'set(N_REGIONS 2)' "$TMPDIR/slot-status-u280/export.cmake"
        ! grep -q 's_slot_decoupled' \
          "$TMPDIR/control-u280/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"
        ! grep -q 's_axi_service_ctrl' \
          "$TMPDIR/stream-only-u280/$service_shell_hdl/dynamic_top.sv"
        ! grep -q 'axil_address_splitter' \
          "$TMPDIR/stream-only-u280/coyote-resident-service-control-fixture_shell/hdl/shell_top.sv"
        ! grep -q 'inst_external_dynamic_service' \
          "$TMPDIR/no-service-v80/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"

        for build in "$TMPDIR/control-u280" "$TMPDIR/control-v80"; do
          cmake --build "$build" --target help > "$build/target-help.txt"
          cmake --build "$build" --target project
          test -f "$build/.coyote_project.stamp"
          test -f "$build/synthesis_analysis.tcl"
          grep -q 'shell_synthesis_checkpoint' "$build/target-help.txt"
          grep -q 'synthesis_analysis' "$build/target-help.txt"
          ${pkgs.tcl}/bin/tclsh \
            ${coyoteRoot}/tests/synthesis_analysis/template_contract.tcl \
            "$build/synthesis_analysis.tcl"
          grep -q 'set cfg(synthesis_analysis_max_paths) 100' "$build/base.tcl"
          grep -q 'set cfg(synthesis_analysis_max_fanout_nets) 100' "$build/base.tcl"

          test -f "$build/timing_oracle.tcl"
          grep -q 'timing_oracle' "$build/target-help.txt"
          ${pkgs.tcl}/bin/tclsh \
            ${coyoteRoot}/tests/timing_oracle/template_contract.tcl \
            "$build/timing_oracle.tcl"
          grep -q 'set cfg(timing_oracle_reject_rqa_below) 3' "$build/base.tcl"
          grep -q 'set cfg(timing_oracle_pass_rqa_at_least) 4' "$build/base.tcl"
          grep -q 'set cfg(timing_oracle_max_paths) 100' "$build/base.tcl"
          grep -q 'set(TIMING_ORACLE_REJECT_RQA_BELOW 3)' "$build/export.cmake"
          grep -q 'set(TIMING_ORACLE_PASS_RQA_AT_LEAST 4)' "$build/export.cmake"
          grep -q 'set(TIMING_ORACLE_MAX_PATHS 100)' "$build/export.cmake"
        done

        if cmake -S "$fixture" -B "$TMPDIR/invalid-synthesis-analysis-policy" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DSYNTHESIS_ANALYSIS_MAX_PATHS:STRING=0; then
          echo 'invalid synthesis-analysis policy unexpectedly configured' >&2
          exit 1
        fi

        if cmake -S "$fixture" -B "$TMPDIR/invalid-timing-oracle-policy" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DTIMING_ORACLE_REJECT_RQA_BELOW:STRING=0; then
          echo 'invalid timing-oracle policy unexpectedly configured' >&2
          exit 1
        fi

        if cmake -S "$fixture" -B "$TMPDIR/malformed-control-abi" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON \
          -DTEST_CONTROL_ABI:STRING=invalid/control; then
          echo 'malformed CONTROL_ABI unexpectedly configured' >&2
          exit 1
        fi

        touch "$out"
      '';

  splitterSimulation =
    pkgs.runCommand "coyote-axil-address-splitter-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        verilator --binary --timing --top-module tb -Wno-fatal -Wno-MULTIDRIVEN \
          -I${coyoteRoot}/hw/hdl/pkg \
          ${coyoteRoot}/hw/tests/axil_splitter_test_pkg.sv \
          ${coyoteRoot}/hw/hdl/pkg/axi_intf.sv \
          ${coyoteRoot}/hw/hdl/common/axil_address_splitter.sv \
          ${coyoteRoot}/hw/tests/axil_address_splitter_tb.sv
        ./obj_dir/Vtb
        touch "$out"
      '';

  coprocessorRenderContract =
    pkgs.runCommand "coyote-coprocessor-render-contract"
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          pkgs.verible
          python
          fakeXilinxTools
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/coprocessor_ports
        python "$fixture/package_count_test.py" \
          ${coyoteRoot}/hw/templates/common/lynx_pkg_tmplt.txt

        render_case() {
          name="$1"
          board="$2"
          ports="$3"
          providers="$4"
          build="$TMPDIR/$name"
          cmake -S "$fixture" -B "$build" \
            -DCYT_DIR=${coyoteRoot} \
            -DFDEV_NAME:STRING="$board" \
            -DBUILD_APP:STRING=0 \
            -DBUILD_STATIC:STRING=0 \
            -DBUILD_SHELL:STRING=1 \
            -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
            -DTEST_N_COPROCESSOR_PORTS:STRING="$ports" \
            -DTEST_REGISTER_PROVIDERS:BOOL="$providers"
          mkdir -p \
            "$build/coyote-coprocessor-port-fixture_shell/hdl" \
            "$build/coyote-coprocessor-port-fixture_shell/xdc"
          (cd "$build" && ${python}/bin/python write_hdl.py 1 0 0)
        }

        render_case one-u280 u280 1 OFF
        render_case two-u280 u280 2 OFF
        render_case one-v80 v80 1 ON
        render_case two-v80 v80 2 ON
        render_case disabled-v80 v80 0 OFF

        app_build="$TMPDIR/app-u280"
        cmake -S "$fixture" -B "$app_build" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=1 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$TMPDIR/one-u280" \
          -DTEST_REGISTER_PROVIDERS:BOOL=OFF
        mkdir -p \
          "$app_build/coyote-coprocessor-port-fixture_config_0/user_c0_0/hdl/wrappers" \
          "$app_build/coyote-coprocessor-port-fixture_config_0/user_c0_0/xdc"
        (cd "$app_build" && ${python}/bin/python write_hdl.py 2 0 0)

        app_v80="$TMPDIR/app-v80"
        cmake -S "$fixture" -B "$app_v80" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=1 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$TMPDIR/two-v80" \
          -DTEST_N_COPROCESSOR_PORTS:STRING=2 \
          -DTEST_REGISTER_PROVIDERS:BOOL=OFF
        mkdir -p \
          "$app_v80/coyote-coprocessor-port-fixture_config_0/user_c0_0/hdl/wrappers" \
          "$app_v80/coyote-coprocessor-port-fixture_config_0/user_c0_0/xdc"
        (cd "$app_v80" && ${python}/bin/python write_hdl.py 2 0 0)

        combined="$TMPDIR/combined-service-u280"
        cmake -S ${coyoteRoot}/tests/resident_service_control -B "$combined" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DN_COPROCESSOR_PORTS:STRING=1 \
          -DTEST_ENABLE_SERVICE:BOOL=ON \
          -DTEST_ENABLE_CONTROL:BOOL=ON
        mkdir -p \
          "$combined/coyote-resident-service-control-fixture_shell/hdl" \
          "$combined/coyote-resident-service-control-fixture_shell/xdc"
        (cd "$combined" && ${python}/bin/python write_hdl.py 1 0 0)

        for build in one-u280 two-u280 one-v80 two-v80; do
          root="$TMPDIR/$build"
          port_shell_hdl="$root/coyote-coprocessor-port-fixture_shell/hdl"
          grep -q 'N_COPROCESSOR_PORTS' "$port_shell_hdl/lynx_pkg.sv"
          grep -q 'coprocessor_0_recv_tdata' "$port_shell_hdl/user_wrapper_c0_0.sv"
          grep -q 'coprocessor_0_mmio_awaddr' "$port_shell_hdl/user_wrapper_c0_0.sv"
          grep -q 'axis_coprocessor_recv' "$port_shell_hdl/dynamic_top.sv"
          grep -q 'set(COPROCESSOR_INTERFACE_VERSION 1)' "$root/export.cmake"
          grep -q 'set(COPROCESSOR_STREAM_DATA_BITS 512)' "$root/export.cmake"
          grep -q 'set(COPROCESSOR_MMIO_DATA_BITS 64)' "$root/export.cmake"
          ! grep -qi 'r5\|a72' "$port_shell_hdl/user_wrapper_c0_0.sv"
          verible-verilog-syntax \
            "$root/coyote-coprocessor-port-fixture_shell/hdl/user_wrapper_c0_0.sv" \
            "$root/coyote-coprocessor-port-fixture_shell/hdl/dynamic_top.sv"
        done

        app_root="$app_build/coyote-coprocessor-port-fixture_config_0/user_c0_0/hdl"
        grep -q 'axis_coprocessor_recv' "$app_root/wrappers/user_wrapper_c0_0.sv"
        grep -q 's_axi_coprocessor_mmio' "$app_root/wrappers/user_wrapper_c0_0.sv"
        grep -q 'axis_coprocessor_recv' "$app_root/wrappers/user_logic_c0_0.sv"
        verible-verilog-syntax \
          "$app_root/wrappers/user_wrapper_c0_0.sv" \
          "$app_root/wrappers/user_logic_c0_0.sv"
        app_v80_hdl="$app_v80/coyote-coprocessor-port-fixture_config_0/user_c0_0/hdl"
        grep -q 'coprocessor_1_recv_tdata' \
          "$app_v80_hdl/wrappers/user_wrapper_c0_0.sv"
        grep -q 'inst_external_dynamic_service' \
          "$combined/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"
        grep -q 'axis_coprocessor_recv' \
          "$combined/coyote-resident-service-control-fixture_shell/hdl/dynamic_top.sv"

        cp -r "$TMPDIR/one-u280" "$TMPDIR/incomplete-shell"
        sed -i '/COPROCESSOR_/d;/N_COPROCESSOR_PORTS/d' "$TMPDIR/incomplete-shell/export.cmake"
        if cmake -S "$fixture" -B "$TMPDIR/incomplete-contract-app" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=1 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$TMPDIR/incomplete-shell" \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1; then
          echo 'application unexpectedly accepted incomplete co-processor shell contract' >&2
          exit 1
        fi

        cp -r "$TMPDIR/one-u280" "$TMPDIR/wrong-width-shell"
        sed -i 's/set(COPROCESSOR_STREAM_DATA_BITS 512)/set(COPROCESSOR_STREAM_DATA_BITS 256)/' \
          "$TMPDIR/wrong-width-shell/export.cmake"
        if cmake -S "$fixture" -B "$TMPDIR/wrong-width-app" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=1 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$TMPDIR/wrong-width-shell" \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1; then
          echo 'application unexpectedly accepted incompatible co-processor width' >&2
          exit 1
        fi

        if cmake -S "$fixture" -B "$TMPDIR/incompatible-app" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=1 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$TMPDIR/one-u280" \
          -DTEST_N_COPROCESSOR_PORTS:STRING=2; then
          echo 'application requiring too many co-processor ports unexpectedly configured' >&2
          exit 1
        fi

        port_hdl=coyote-coprocessor-port-fixture_shell/hdl
        test "$(grep -c 'provider to application stream' \
          "$TMPDIR/one-u280/$port_hdl/user_wrapper_c0_0.sv")" -eq 1
        test "$(grep -c 'provider to application stream' \
          "$TMPDIR/two-u280/$port_hdl/user_wrapper_c0_0.sv")" -eq 2
        grep -q 'set(COPROCESSOR_PROVIDER_COUNT 2)' "$TMPDIR/one-v80/export.cmake"
        grep -q '1|mock-r5|r5|baremetal|fixture-runtime|1|1' "$TMPDIR/one-v80/export.cmake"
        grep -q '2|mock-a72|a72|baremetal|fixture-runtime|1|1' "$TMPDIR/one-v80/export.cmake"

        ! grep -q 'COPROCESSOR_' "$TMPDIR/disabled-v80/export.cmake"
        ! grep -q 'axis_coprocessor' \
          "$TMPDIR/disabled-v80/coyote-coprocessor-port-fixture_shell/hdl/user_wrapper_c0_0.sv"

        if cmake -S "$fixture" -B "$TMPDIR/duplicate-endpoint" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1 \
          -DTEST_REGISTER_PROVIDERS:BOOL=ON \
          -DTEST_DUPLICATE_ENDPOINT:BOOL=ON; then
          echo 'duplicate co-processor endpoint unexpectedly configured' >&2
          exit 1
        fi

        touch "$out"
      '';

  r5PlatformRenderContract =
    pkgs.runCommand "coyote-v80-r5-platform-render-contract"
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          pkgs.tcl
          pkgs.verible
          python
          fakeXilinxTools
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/coprocessor_ports

        configure_case() {
          name="$1"
          enabled="$2"
          build="$TMPDIR/$name"
          cmake -S "$fixture" -B "$build" \
            -DCYT_DIR=${coyoteRoot} \
            -DFDEV_NAME:STRING=v80 \
            -DBUILD_APP:STRING=0 \
            -DBUILD_STATIC:STRING=1 \
            -DBUILD_SHELL:STRING=0 \
            -DTEST_EN_PR:STRING=0 \
            -DEN_SHELL_PBLOCK:STRING=0 \
            -DTEST_N_COPROCESSOR_PORTS:STRING=0 \
            -DTEST_REGISTER_PROVIDERS:BOOL=OFF \
            -DEN_V80_R5_PLATFORM:STRING="$enabled"
        }

        configure_case disabled 0
        configure_case enabled 1

        cmake -S "$fixture" -B "$TMPDIR/provider-static" \
          -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=1 -DBUILD_SHELL:STRING=0 \
          -DTEST_EN_PR:STRING=0 -DEN_SHELL_PBLOCK:STRING=0 \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1 -DTEST_ENABLE_R5_PROVIDER:BOOL=ON \
          -DEN_V80_R5_PLATFORM:STRING=1
        if cmake -S "$fixture" -B "$TMPDIR/provider-uclk" \
          -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=1 -DBUILD_SHELL:STRING=0 \
          -DTEST_EN_PR:STRING=0 -DEN_SHELL_PBLOCK:STRING=0 -DEN_UCLK:STRING=1 \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1 -DTEST_ENABLE_R5_PROVIDER:BOOL=ON \
          -DEN_V80_R5_PLATFORM:STRING=1; then
          echo 'R5 provider unexpectedly accepted a separate application clock' >&2
          exit 1
        fi
        # This is HDL generation only, using fake Xilinx executables. Satisfy
        # CMake's exported-checkpoint existence contract without running static
        # synthesis; this marker is never opened by Vivado or used as evidence.
        mkdir -p "$TMPDIR/provider-static/checkpoints"
        printf 'render-only checkpoint marker; not a DCP\n' > \
          "$TMPDIR/provider-static/checkpoints/static_synthed_v80_gen4.dcp"
        cmake -S "$fixture" -B "$TMPDIR/provider-shell" \
          -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=1 \
          -DTEST_EN_PR:STRING=1 -DEN_SHELL_PBLOCK:STRING=0 \
          -DSTATIC_PATH:STRING="$TMPDIR/provider-static/checkpoints" \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1 -DTEST_ENABLE_R5_PROVIDER:BOOL=ON \
          -DEN_V80_R5_PLATFORM:STRING=0
        mkdir -p \
          "$TMPDIR/provider-static/coyote-coprocessor-port-fixture_static/hdl/static" \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl" \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/xdc"
        (cd "$TMPDIR/provider-static" && ${python}/bin/python write_hdl.py 0 0 0)
        (cd "$TMPDIR/provider-shell" && ${python}/bin/python write_hdl.py 1 0 0)

        ! grep -q 'V80_R5_' "$TMPDIR/disabled/export.cmake"
        ! grep -q 'v80_r5_platform\|v80_r5_lpd\|v80_r5_scratch\|platform_dir' \
          "$TMPDIR/disabled/base.tcl"
        test ! -e "$TMPDIR/disabled/export_platform.tcl"
        cmake --build "$TMPDIR/disabled" --target help > "$TMPDIR/disabled-targets"
        if grep -q '^\.\.\. platform$' "$TMPDIR/disabled-targets"; then
          echo 'disabled build unexpectedly exposes the R5 platform target' >&2
          exit 1
        fi

        grep -q 'set(EN_V80_R5_PLATFORM 1)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_PROCESSOR psv_cortexr5_0)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_LPD_DATA_BITS 32)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_LPD_CLOCK_HZ 33333333)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_SCRATCH_BASE 2147483648)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_SCRATCH_BYTES 4096)' "$TMPDIR/enabled/export.cmake"
        grep -q 'set(V80_R5_PLATFORM_XSA platform/cyt_top.xsa)' "$TMPDIR/enabled/export.cmake"
        grep -Eq 'set cfg\(en_v80_r5_platform\)[[:space:]]+1' "$TMPDIR/enabled/base.tcl"
        grep -q 'write_hw_platform -fixed -force' "$TMPDIR/enabled/export_platform.tcl"
        grep -q 'V80_R5_PLATFORM_DESIGN_PASS' "$TMPDIR/enabled/check_v80_r5_platform.tcl"
        cmake --build "$TMPDIR/enabled" --target help > "$TMPDIR/enabled-targets"
        grep -q '^\.\.\. platform$' "$TMPDIR/enabled-targets"
        grep -q '^\.\.\. platform-design-check$' "$TMPDIR/enabled-targets"

        tclsh <<'EOF'
        foreach source_file {
          "${coyoteRoot}/hw/bd/versal/cr_pci.tcl"
          "${coyoteRoot}/scripts/ip_inst/common_infrastructure.tcl"
          "${coyoteRoot}/scripts/checks/check_v80_r5_provider_project.tcl.in"
        } {
          set handle [open $source_file r]
          set source [read $handle]
          close $handle
          if {![info complete $source]} {
            puts stderr "$source_file is syntactically incomplete"
            exit 1
          }
        }
        EOF

        grep -q 'CONFIG.PS_PMC_CONFIG_APPLIED {1}' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'versal_cips_0/M_AXI_LPD' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'r5_scratch_ctrl/S_AXI/Mem0' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'versal_cips_0/pl0_resetn' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl

        grep -Eq 'set cfg\(en_v80_r5_provider\)[[:space:]]+1' "$TMPDIR/provider-static/base.tcl"
        grep -q 'r5_provider_clock_converter.*xilinx.com:ip:smartconnect:1.0' \
          ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        ! grep -q 'xilinx.com:ip:axi_clock_converter' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'append xclk_busif ":r5_provider"' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'get_bd_addr_segs r5_provider/Reg' ${coyoteRoot}/hw/bd/versal/cr_pci.tcl
        grep -q 'm_axi_r5_provider' ${coyoteRoot}/hw/templates/versal/static_top_tmplt.txt
        grep -q 's_axi_r5_provider_awaddr' ${coyoteRoot}/hw/templates/common/shell_top_tmplt.txt
        cmake --build "$TMPDIR/provider-static" --target help > "$TMPDIR/provider-static-targets"
        cmake --build "$TMPDIR/provider-shell" --target help > "$TMPDIR/provider-shell-targets"
        grep -q '^\.\.\. provider-project-design-check$' "$TMPDIR/provider-static-targets"
        grep -q '^\.\.\. provider-project-design-check$' "$TMPDIR/provider-shell-targets"
        grep -q 'V80_R5_PROVIDER_PROJECT_PASS' \
          "$TMPDIR/provider-static/check_v80_r5_provider_project.tcl"
        grep -q 'r5_coprocessor_provider_stack' \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/dynamic_top.sv"
        grep -q ') inst_r5_provider (' \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/dynamic_top.sv"
        grep -q 'r5_provider_axil_ccross inst_r5_provider_ccross' \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/shell_top.sv"
        grep -q 'addr_width <= 32 ? "4G" : "16E"' \
          ${coyoteRoot}/scripts/ip_inst/common_infrastructure.tcl
        grep -q 'create_bd_port -dir I -type clk -freq_hz' \
          ${coyoteRoot}/scripts/ip_inst/common_infrastructure.tcl
        grep -q 'axil_clock_converter 64 64 $cfg(aclk_f) $cfg(uclk_f)' \
          ${coyoteRoot}/scripts/ip_inst/common_infrastructure.tcl
        grep -q 'axil_clock_converter_32 32 32 $cfg(sclk_f) $cfg(aclk_f)' \
          ${coyoteRoot}/scripts/ip_inst/common_infrastructure.tcl
        grep -q 's_axi_coprocessor_ctrl(axi_coprocessor_ctrl)' \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/shell_top.sv"
        provider_static_hdl=coyote-coprocessor-port-fixture_static/hdl/static
        verible-verilog-syntax \
          "$TMPDIR/provider-static/$provider_static_hdl/static_top.sv" \
          "$TMPDIR/provider-static/$provider_static_hdl/cyt_top.sv" \
          "$TMPDIR/provider-static/$provider_static_hdl/shell_top.sv" \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/dynamic_top.sv" \
          "$TMPDIR/provider-shell/coyote-coprocessor-port-fixture_shell/hdl/shell_top.sv"

        for invalid in u280 shell pr bad-boolean; do
          args=(
            -DCYT_DIR=${coyoteRoot}
            -DFDEV_NAME:STRING=v80
            -DBUILD_APP:STRING=0
            -DBUILD_STATIC:STRING=1
            -DBUILD_SHELL:STRING=0
            -DTEST_EN_PR:STRING=0
            -DEN_SHELL_PBLOCK:STRING=0
            -DTEST_N_COPROCESSOR_PORTS:STRING=0
            -DTEST_REGISTER_PROVIDERS:BOOL=OFF
            -DEN_V80_R5_PLATFORM:STRING=1
          )
          case "$invalid" in
            u280) args+=( -DFDEV_NAME:STRING=u280 ) ;;
            shell) args+=( -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=1 ) ;;
            pr) args+=( -DTEST_EN_PR:STRING=1 ) ;;
            bad-boolean) args+=( -DEN_V80_R5_PLATFORM:STRING=yes ) ;;
          esac
          if cmake -S "$fixture" -B "$TMPDIR/reject-$invalid" "''${args[@]}"; then
            echo "invalid R5 platform case unexpectedly configured: $invalid" >&2
            exit 1
          fi
        done

        touch "$out"
      '';

  qdmaReadWrapperSimulation =
    pkgs.runCommand "coyote-qdma-read-wrapper-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        bash ${coyoteRoot}/hw/tests/run_qdma_rd_wrapper_test.sh ${coyoteRoot}
        bash ${coyoteRoot}/hw/tests/run_req_parser_packetization_test.sh ${coyoteRoot}
        touch "$out"
      '';

  residentDiscoverySimulation =
    pkgs.runCommand "coyote-resident-discovery-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        python3 ${coyoteRoot}/tests/resident_service_control/discovery.py
        touch "$out"
      '';

  coprocessorControlSimulation =
    pkgs.runCommand "coyote-coprocessor-control-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        verilator --binary --timing --assert --top-module coprocessor_control_target_tb \
          -Wall -Wno-fatal ${coyoteRoot}/hw/hdl/coprocessor/coprocessor_control_target.sv \
          ${coyoteRoot}/hw/tests/coprocessor_control_target_tb.sv
        ./obj_dir/Vcoprocessor_control_target_tb
        touch "$out"
      '';

  axiTieOffSimulation =
    pkgs.runCommand "coyote-axi-master-tie-off-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        verilator --binary --timing --assert --top-module axi_tie_off_tb -Wall -Wno-fatal \
          -I${coyoteRoot}/hw/hdl/pkg \
          ${coyoteRoot}/hw/tests/qdma_wr_test_pkg.sv \
          ${coyoteRoot}/hw/hdl/pkg/axi_intf.sv \
          ${coyoteRoot}/hw/tests/axi_tie_off_tb.sv
        ./obj_dir/Vaxi_tie_off_tb
        touch "$out"
      '';

  # Peer link: two Aurora transports over a behavioral Aurora link (frame
  # delivery, flow control, every epoch-ending loss), and the byte-lane wire
  # contract. Present only in Coyote sources with the peer link.
  peerLinkSources = builtins.pathExists "${coyoteRoot}/hw/tests/peer/${peerLinkTest}";
  peerLinkTest = "run_peer_aurora_transport_test.sh";
  peerTransportSimulation =
    pkgs.runCommand "coyote-peer-aurora-transport-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        bash ${coyoteRoot}/hw/tests/peer/run_peer_aurora_transport_test.sh | tee log
        grep -q '^PASS peer_aurora_transport_tb' log
        bash ${coyoteRoot}/hw/tests/peer/run_peer_aurora_byte_lanes_test.sh | tee log
        grep -q '^PASS peer_aurora_byte_lanes_tb' log
        touch "$out"
      '';

  qdmaWriteWrapperSimulation =
    pkgs.runCommand "coyote-qdma-write-wrapper-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.gnumake
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        bash ${coyoteRoot}/hw/tests/run_qdma_wr_wrapper_test.sh
        touch "$out"
      '';

  scalarTimingGroupContracts =
    pkgs.runCommand "coyote-scalar-timing-group-contracts"
      {
        nativeBuildInputs = [ pkgs.tcl ];
      }
      ''
        set -euo pipefail
        ${pkgs.tcl}/bin/tclsh ${coyoteRoot}/tests/synthesis_analysis/template_contract.tcl \
          ${coyoteRoot}/scripts/dyn/synthesis_analysis.tcl.in
        ${pkgs.tcl}/bin/tclsh ${coyoteRoot}/tests/timing_oracle/template_contract.tcl \
          ${coyoteRoot}/scripts/dyn/timing_oracle.tcl.in
        touch "$out"
      '';

  coprocessorSimulation =
    pkgs.runCommand "coyote-coprocessor-port-gateway-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        verilator --binary --timing --assert --top-module coprocessor_port_gateway_tb \
          -Wall -Wno-fatal \
          ${coyoteRoot}/hw/hdl/coprocessor/coprocessor_port_gateway.sv \
          ${coyoteRoot}/hw/tests/coprocessor_port_gateway_tb.sv
        ./obj_dir/Vcoprocessor_port_gateway_tb
        touch "$out"
      '';

  coprocessorHostApi =
    pkgs.runCommand "coyote-coprocessor-host-api"
      {
        nativeBuildInputs = [ pkgs.stdenv.cc ];
      }
      ''
        set -euo pipefail
        c++ -std=c++17 -Wall -Wextra -Werror \
          -I${coyoteRoot}/sw/include \
          ${coyoteRoot}/sw/src/cCoprocessor.cpp \
          ${coyoteRoot}/tests/coprocessor_ports/model_test.cpp \
          -o coprocessor-model-test
        ./coprocessor-model-test
        touch "$out"
      '';

  r5ProviderSimulation =
    pkgs.runCommand "coyote-r5-provider-simulation"
      {
        nativeBuildInputs = [
          pkgs.stdenv.cc
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        verilator --binary --timing --assert --top-module r5_packet_queue_provider_tb \
          -Wall -Wno-fatal \
          ${coyoteRoot}/hw/hdl/coprocessor/r5_packet_queue_provider.sv \
          ${coyoteRoot}/hw/tests/r5_packet_queue_provider_tb.sv
        ./obj_dir/Vr5_packet_queue_provider_tb
        touch "$out"
      '';

  r5ProviderStackLint =
    pkgs.runCommand "coyote-r5-provider-stack-lint"
      {
        nativeBuildInputs = [ pkgs.verilator ];
      }
      ''
        set -euo pipefail
        verilator --lint-only --top-module r5_coprocessor_provider_stack \
          -Wall -Wno-fatal \
          ${coyoteRoot}/hw/hdl/coprocessor/coprocessor_port_gateway.sv \
          ${coyoteRoot}/hw/hdl/coprocessor/coprocessor_control_target.sv \
          ${coyoteRoot}/hw/hdl/coprocessor/r5_packet_queue_provider.sv \
          ${coyoteRoot}/hw/hdl/coprocessor/r5_coprocessor_provider_stack.sv
        touch "$out"
      '';

  r5ProviderModel =
    pkgs.runCommand "coyote-r5-provider-model"
      {
        nativeBuildInputs = [ pkgs.stdenv.cc ];
      }
      ''
        set -euo pipefail
        c++ -std=c++20 -O2 -Wall -Wextra -Werror \
          ${coyoteRoot}/tests/coprocessor_ports/r5_provider_model_test.cpp \
          -o r5-provider-model-test
        ./r5-provider-model-test
        touch "$out"
      '';

  mkCoprocessorApplicationRender =
    {
      appSource,
      pname ? "coyote-coprocessor-application-render",
    }:
    pkgs.runCommand pname
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          pkgs.verible
          python
          fakeXilinxTools
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/coprocessor_ports
        shell_build="$TMPDIR/provider-shell"
        cmake -S "$fixture" -B "$shell_build" \
          -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=0 -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=1 \
          -DTEST_EN_PR:STRING=1 -DEN_SHELL_PBLOCK:STRING=0 \
          -DSTATIC_PATH:STRING=${coyoteRoot}/hw/checkpoints \
          -DTEST_N_COPROCESSOR_PORTS:STRING=1 -DTEST_ENABLE_R5_PROVIDER:BOOL=ON
        mkdir -p \
          "$shell_build/coyote-coprocessor-port-fixture_shell/hdl" \
          "$shell_build/coyote-coprocessor-port-fixture_shell/xdc"
        (cd "$shell_build" && ${python}/bin/python write_hdl.py 1 0 0)

        app_build="$TMPDIR/provider-app"
        cmake -S ${appSource} -B "$app_build" \
          -DCYT_DIR=${coyoteRoot} -DFDEV_NAME:STRING=v80 \
          -DBUILD_APP:STRING=1 -DBUILD_STATIC:STRING=0 -DBUILD_SHELL:STRING=0 \
          -DSHELL_PATH:STRING="$shell_build"
        wrapper_root="$app_build/coyote-coprocessor-application-fixture_config_0/user_c0_0/hdl"
        mkdir -p "$wrapper_root/wrappers" \
          "$app_build/coyote-coprocessor-application-fixture_config_0/user_c0_0/xdc"
        (cd "$app_build" && ${python}/bin/python write_hdl.py 2 0 0)

        grep -q '`include "vfpga_top.svh"' "$wrapper_root/wrappers/user_logic_c0_0.sv"
        grep -q 'inst_coprocessor_fixture' ${appSource}/src/vfpga_top.svh
        test -f ${appSource}/src/hdl/coprocessor_application_fixture.sv
        grep -q 'coprocessor_0_recv_tdata' "$wrapper_root/wrappers/user_wrapper_c0_0.sv"
        {
          echo 'module vfpga_top_syntax_fixture;'
          cat ${appSource}/src/vfpga_top.svh
          echo 'endmodule'
        } > "$TMPDIR/vfpga_top_syntax_fixture.sv"
        verible-verilog-syntax \
          ${appSource}/src/hdl/coprocessor_application_fixture.sv \
          "$TMPDIR/vfpga_top_syntax_fixture.sv" \
          "$wrapper_root/wrappers/user_logic_c0_0.sv" \
          "$wrapper_root/wrappers/user_wrapper_c0_0.sv"
        touch "$out"
      '';

  physicalTclGeneration =
    pkgs.runCommand "coyote-u280-generated-physical-tcl-contract"
      {
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.gnumake
          pkgs.stdenv.cc
          python
          fakeXilinxTools
        ];
      }
      ''
        set -euo pipefail
        fixture=${coyoteRoot}/tests/resident_service_control
        build="$TMPDIR/generated-u280-place"
        cmake -S "$fixture" -B "$build" \
          -DCYT_DIR=${coyoteRoot} \
          -DFDEV_NAME:STRING=u280 \
          -DBUILD_APP:STRING=0 \
          -DBUILD_STATIC:STRING=0 \
          -DBUILD_SHELL:STRING=1 \
          -DSTATIC_PATH=${coyoteRoot}/hw/checkpoints \
          -DIMMUTABLE_IMPLEMENTATION_STAGES:BOOL=ON \
          -DIMPLEMENTATION_PHASE:STRING=place \
          -DIMPLEMENTATION_INPUT_DCP:FILEPATH="$build/checkpoints/input.dcp" \
          -DIMPLEMENTATION_OUTPUT_DCP:FILEPATH="$build/checkpoints/output.dcp" \
          -DIMPLEMENTATION_COMPLETION_PATH:FILEPATH="$build/checkpoints/place_complete" \
          -DIMPLEMENTATION_REPORT_DIR:PATH="$build/reports" \
          -DIMPLEMENTATION_TELEMETRY_PATH:FILEPATH="$build/reports/physical.json" \
          -DIMPLEMENTATION_OPT_DIRECTIVE:STRING=Explore

        test -f "$build/base.tcl"
        test -f "$build/physical_stage.tcl"
        chmod u+w "$build/base.tcl" "$build/physical_stage.tcl"
        ${python}/bin/python \
          ${../nix/tools/patch-u280-vivado-2023.2-physical-stage.py} \
          "$build/base.tcl" "$build/physical_stage.tcl"

        grep -F 'set prefix [format "shell_%s" $phase]' "$build/base.tcl" >/dev/null
        timing_path_line='set timing_path [file join $report_dir '
        timing_path_line+='[format "%s_timing_summary%s.rpt" $prefix $report_suffix]]'
        grep -F "$timing_path_line" \
          "$build/base.tcl" >/dev/null
        if grep -F '$report_dir/_' "$build/base.tcl" >/dev/null; then
          echo 'generated physical Tcl lost a runtime report name component' >&2
          exit 1
        fi

        awk '
          /^        place \{/ { copying = 1 }
          /^        route \{/ { copying = 0 }
          copying { print }
        ' "$build/physical_stage.tcl" > "$build/place-case.tcl"
        grep -F 'opt_design -directive $directive' "$build/place-case.tcl" >/dev/null
        grep -F 'place_design -directive $place_directive' "$build/place-case.tcl" >/dev/null
        grep -F 'if {[info exists cfg(peer_backend)] && $cfg(peer_backend) eq "aurora_qsfp1"} {' \
          "$build/physical_stage.tcl" >/dev/null
        grep -F 'gt1_rxp_in[0] G53' "$build/physical_stage.tcl" >/dev/null
        # Execute the generated relocation command with placed-port properties.
        awk '
          /^    if .*cfg\(peer_backend\).*aurora_qsfp1/ { copying = 1 }
          copying { print }
          copying && /^    \}/ { exit }
        ' "$build/physical_stage.tcl" > "$build/relocate.tcl"
        cat > "$build/port-placement-test.tcl" <<'EOF'
        proc get_ports {args} {
          global pin pins
          set port [lindex [lindex $args end] 0]
          if {![info exists pins($port)]} { set pins($port) $pin }
          return $port
        }
        proc get_cells {args} { return channel }
        proc get_property {property object} {
          global pins expected_loc
          if {$object eq "channel"} { return $expected_loc }
          if {$property eq "PACKAGE_PIN"} { return $pins($object) }
          if {$property eq "LOC"} { return GTYE4_COMMON_X0Y11 }
          error "Unexpected property $property"
        }
        proc reset_property {property object} {
          global resets
          lappend resets [list $property $object]
        }
        proc set_property {property value object} {
          global writes pins
          lappend writes [list $property $value $object]
          if {$property eq "PACKAGE_PIN"} { set pins($object) $value }
        }
        set cfg(peer_backend) aurora_qsfp1
        set resets {}
        set writes {}
        source [lindex $argv 0]
        if {[array size pins] == 0} { error "No ports exercised" }
        if {$resets ne {} || $writes ne {}} {
          error "Matching package pins with site-valued LOC must remain untouched"
        }
        set pins(gt1_refclk_n) WRONG_PIN
        source [lindex $argv 0]
        if {$resets ne {{LOC gt1_refclk_n} {PACKAGE_PIN gt1_refclk_n}} ||
            $writes ne {{PACKAGE_PIN M43 gt1_refclk_n} {LOC M43 gt1_refclk_n}} ||
            $pins(gt1_refclk_n) ne "M43"} {
          error "Mismatching package pin must relocate only the affected port"
        }
        EOF
        ${pkgs.tcl}/bin/tclsh "$build/port-placement-test.tcl" "$build/relocate.tcl"
        grep -F 'gen_channel_container\[24\]' "$build/physical_stage.tcl" >/dev/null
        grep -F 'Expected exactly one Aurora channel' "$build/physical_stage.tcl" >/dev/null
        grep -F '3 GTYE4_CHANNEL_X0Y44 2 GTYE4_CHANNEL_X0Y45' \
          "$build/physical_stage.tcl" >/dev/null
        opt_line="$(grep -n 'opt_design' "$build/place-case.tcl" | head -1 | cut -d: -f1)"
        place_line="$(grep -n 'place_design' "$build/place-case.tcl" | head -1 | cut -d: -f1)"
        test "$opt_line" -lt "$place_line"

        checkpoint_line="$(grep -n 'write_checkpoint -force' "$build/physical_stage.tcl" |
          cut -d: -f1)"
        observation_line="$(grep -n 'write_implementation_observations' \
          "$build/physical_stage.tcl" | tail -1 | cut -d: -f1)"
        test "$checkpoint_line" -lt "$observation_line"
        touch "$out"
      '';

  hostApiCompile =
    pkgs.runCommand "coyote-resident-service-control-host-api-compile"
      {
        nativeBuildInputs = [ pkgs.stdenv.cc ];
      }
      ''
        set -euo pipefail
        cat > contract.cpp <<'EOF'
        #include <coyote/cResidentServiceControl.hpp>
        static_assert(sizeof(coyote::cyt_service_ctrl_op) == 16);
        static_assert(sizeof(coyote::cyt_service_ctrl_batch) == 1032);
        int main() { return 0; }
        EOF
        c++ -std=c++17 -Wall -Wextra -I${coyoteRoot}/sw/include \
          -c ${coyoteRoot}/sw/src/cResidentServiceControl.cpp -o control.o
        c++ -std=c++17 -Wall -Wextra -I${coyoteRoot}/sw/include \
          contract.cpp control.o -o contract
        ./contract
        touch "$out"
      '';
in
{
  inherit
    appLinkIntegrityContract
    coprocessorHostApi
    coprocessorRenderContract
    coprocessorSimulation
    hlsToolSelectionContract
    hostApiCompile
    mkCoprocessorApplicationRender
    physicalTclGeneration
    r5PlatformRenderContract
    r5ProviderModel
    r5ProviderSimulation
    r5ProviderStackLint
    qdmaWriteWrapperSimulation
    qdmaReadWrapperSimulation
    peerLinkSources
    peerTransportSimulation
    residentDiscoverySimulation
    coprocessorControlSimulation
    axiTieOffSimulation
    scalarTimingGroupContracts
    renderContract
    routeValidationContract
    splitterSimulation
    ;
}
