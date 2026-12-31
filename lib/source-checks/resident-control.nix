# Resident-service control: rendering on both boards, the AXI-Lite splitter,
# discovery and the host API.
scope:
let
  inherit (scope)
    coyoteRoot
    fakeXilinxTools
    pkgs
    python
    v80C2hCrcAllGenerations
    ;
in
{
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
}
