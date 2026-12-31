# Template and project-generation contracts of Coyote's build flow:
# app link integrity, HLS tool selection, routed-flow validation and
# scalar timing groups.
scope:
let
  inherit (scope)
    coyoteRoot
    pkgs
    ;
in
{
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
}
