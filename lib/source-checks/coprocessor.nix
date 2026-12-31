# The co-processor port: rendering, the control target, the port gateway,
# the host API and application rendering.
scope:
let
  inherit (scope)
    coyoteRoot
    fakeXilinxTools
    pkgs
    python
    ;
in
{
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
}
