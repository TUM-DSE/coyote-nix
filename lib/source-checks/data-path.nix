# Data-path blocks: the QDMA read and write wrappers, the AXI tie-off and
# the peer transport.
scope:
let
  inherit (scope)
    coyoteRoot
    pkgs
    ;
in
rec {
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
}
