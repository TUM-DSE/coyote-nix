# The simulation project of a board (for xdb sim).
scope:
let
  inherit (scope)
    mkStage
    projectName
    ;
in
{
  mkCoyoteSimPackage =
    {
      pname,
      board,
      xilinxVersion,
      cmakeFlags ? [ ],
      preBuildSetup ? "",
      simset ? "sim_1",
      mode ? "behavioral",
      stageBuilder ? mkStage,
    }:
    stageBuilder {
      inherit
        pname
        board
        xilinxVersion
        cmakeFlags
        preBuildSetup
        ;
      buildCommands = [
        "make sim"
        ''
                    runtime_prep_script="$build_dir/prepare-sim-runtime.tcl"
                    cat > "$runtime_prep_script" <<EOF
          set proj [file normalize "$build_dir/sim/${projectName}.xpr"]
          open_project \$proj
          launch_simulation -simset ${simset} -mode ${mode} -scripts_only
          close_project
          exit 0
          EOF
                    vivado -mode batch -source "$runtime_prep_script"

                    runtime_dir="$build_dir/sim/${projectName}.sim/${simset}/behav/xsim"
                    if ! find "$runtime_dir" -type f -name compile.sh | grep -q .; then
                      echo "ERROR: launch_simulation -scripts_only did not produce compile.sh" \
                        "under $runtime_dir" >&2
                      exit 1
                    fi
                    if ! find "$runtime_dir" -type f -name elaborate.sh | grep -q .; then
                      echo "ERROR: launch_simulation -scripts_only did not produce elaborate.sh" \
                        "under $runtime_dir" >&2
                      exit 1
                    fi
                    if ! find "$runtime_dir" -type f -name simulate.sh | grep -q .; then
                      echo "ERROR: launch_simulation -scripts_only did not produce simulate.sh" \
                        "under $runtime_dir" >&2
                      exit 1
                    fi
        ''
      ];
      expectedPaths = [ "sim/${projectName}.xpr" ];
      extraInstallPhase = ''
        bash ${../../nix/tools/prepare-xdb-sim-runtime.sh} "$build_dir/sim" "$out/project/sim" \
          "${xilinxVersion}" "${projectName}.xpr"
      '';
      description = "Coyote simulation project for ${board.platform}";
    };
}
