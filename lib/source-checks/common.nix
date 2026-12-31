# Tools the source checks share: Python with Jinja2 and inert Xilinx tools.
scope:
let
  inherit (scope)
    coyoteRoot
    pkgs
    ;
in
{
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
}
