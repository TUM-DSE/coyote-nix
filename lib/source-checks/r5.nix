# The V80 R5 platform and its packet-queue provider.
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
}
