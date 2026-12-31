# The physical-stage Tcl that Coyote generates for the U280.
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
          ${../../nix/tools/patch-u280-vivado-2023.2-physical-stage.py} \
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
}
