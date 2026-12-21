# Coyote's examples (examples/<directory>) and what building them needs.
#
# boards lists the boards an example works on, following the support table in
# Coyote's examples/README.md, restricted to boards coyote-nix has profiles
# for. services is the shell the example's application needs, in
# mkCoyoteShell's terms; mkCoyoteExamples checks it against the example's
# CMakeLists.txt. optimize mirrors the example's BUILD_OPT.
#
# Examples without hardware run against other examples' bitstreams.
#
# hwPatch.<board> is a shell snippet run in a copy of the example's hw
# directory. hwOverlay is a directory copied over the example's hw/src (the
# vFPGA body, vfpga_top.svh with hdl/ and init_ip.tcl), for building the
# example's static and shell with another application.
let
  bothBoards = [
    "u280"
    "v80"
  ];
in
{
  hello_world = {
    directory = "01_hello_world";
    boards = bothBoards;
    services.cardMemory = 1;
    optimize = true;
  };
  hls_vadd = {
    directory = "02_hls_vadd";
    boards = bothBoards;
    services.hostStreams = 2;
  };
  # mkCoyoteShell builds shells with one vFPGA, so this example is built in
  # one piece.
  multitenancy = {
    directory = "03_multitenancy";
    boards = bothBoards;
    services.vfpgas = 4;
    optimize = true;
    monolithic = true;
  };
  user_interrupts = {
    directory = "04_user_interrupts";
    boards = bothBoards;
    services = { };
  };
  # Loads shell bitstreams built by other examples.
  reconfigure_shell = {
    directory = "05_reconfigure_shell";
    hardware = false;
  };
  # Moves data between the FPGA and an AMD Instinct GPU, with any shell.
  gpu_p2p = {
    directory = "06_gpu_p2p";
    hardware = false;
    gpu = true;
  };
  perf_fpga = {
    directory = "07_perf_fpga";
    boards = bothBoards;
    services = { };
  };
  multithreading = {
    directory = "08_multithreading";
    boards = bothBoards;
    services.hostStreams = 4;
  };
  # Coyote does not support networking on the V80 yet.
  perf_rdma = {
    directory = "09_perf_rdma";
    boards = [ "u280" ];
    services = {
      hostStreams = 2;
      rdma = true;
    };
    optimize = true;
  };
  # The example hardcodes the U55C and its floorplan. Coyote ships floorplans
  # only for the U55C and the V80, so switch it to the V80 settings, as the
  # example's README instructs. Its two configurations need a shell that
  # mkCoyoteShell cannot build yet, so it is built in one piece.
  app_reconfiguration = {
    directory = "10_app_reconfiguration";
    boards = [ "v80" ];
    services = {
      hostStreams = 2;
      configurations = 2;
    };
    monolithic = true;
    hwPatch.v80 = ''
      sed -i \
        -e 's|^set(FDEV_NAME "u55c")$|# &|' \
        -e 's|^set(FPLAN_PATH \(.*\)_u55c\.xdc")$|# &|' \
        -e 's|^# \(set(FDEV_NAME "v80")\)$|\1|' \
        -e 's|^# \(set(EN_SHELL_PBLOCK 0)\)$|\1|' \
        -e 's|^# \(set(FPLAN_PATH .*_v80\.xdc")\)$|\1|' \
        CMakeLists.txt
      grep -qx 'set(FDEV_NAME "v80")' CMakeLists.txt
      grep -qx 'set(EN_SHELL_PBLOCK 0)' CMakeLists.txt
      grep -q '^set(FPLAN_PATH .*_v80\.xdc")$' CMakeLists.txt
      ! grep -q '^set(FDEV_NAME "u55c")' CMakeLists.txt
    '';
  };
  # The following examples exist only in newer Coyote versions. They bring
  # their own static or network setup, so each is built in one piece.

  # Two U280s linked over QSFP1 with Aurora; running it needs both cards cabled.
  aurora_loopback = {
    directory = "13_aurora_loopback";
    boards = [ "u280" ];
    services.hostStreams = 1;
    optimize = true;
    monolithic = true;
    # Coyote skips the post-opt shell checkpoints with Aurora on QSFP1, as
    # Vivado 2023.2 can crash writing them.
    boardOptions.u280.skipIntermediateRouteCheckpoints = true;
  };
  # The V80's on-card R5 CPU working with a vFPGA as its co-processor.
  amc_ping = {
    directory = "14_amc_ping";
    boards = [ "v80" ];
    services.hostStreams = 1;
    optimize = true;
    monolithic = true;
  };
  # Example 14 with the V80's A72 (APU) enabled: the static layer gains the
  # APU's NoC path to DDR4, the APU IPI for TF-A and the 64 MB host window onto
  # DDR, and the PDI starts a bare-metal A72 first-light image. The static
  # clock stays at the shipped V80 static's 333 MHz. The base PDI and
  # firmware are kept so mkCoyoteV80ApuBootImage can recombine the PDI with
  # TF-A, U-Boot and the device tree.
  apu_linux = {
    directory = "14_amc_ping";
    boards = [ "v80" ];
    services.hostStreams = 1;
    optimize = true;
    monolithic = true;
    hwPatch.v80 = ''
      sed -i 's|^set(EN_V80_R5_PROVIDER 1)$|&\nset(EN_APU 1)\nset(SCLK_F 333)|' CMakeLists.txt
      grep -qx 'set(EN_APU 1)' CMakeLists.txt
      grep -qx 'set(SCLK_F 333)' CMakeLists.txt
    '';
    boardOptions.v80.finalArtifacts = [
      "cyt_top.pdi"
      "cyt_top.ltx"
      "cyt_top.bif"
      "cyt_top_base.pdi"
      "cyt_top_combine.bif"
      "static_files/r5_provider.elf"
      "static_files/apu.elf"
      "gen_files/cpm_data.cdo"
      "gen_files/cpm_pre_data.cdo"
      "gen_files/cpm_post_data.cdo"
      "gen_files/cpm_win_data.cdo"
      "gen_files/fpd_data.cdo"
      "gen_files/lpd_data.cdo"
      "gen_files/pmc_data.cdo"
    ];
  };
  # Raw Ethernet through the V80's DCMAC; running it needs a peer on QSFP.
  dcmac = {
    directory = "15_dcmac";
    boards = [ "v80" ];
    services.hostStreams = 1;
    optimize = true;
    monolithic = true;
  };
  # 15 vFPGAs, the most the shipped static layers take, each running a
  # loopback. mkCoyoteShell builds one vFPGA, so it is built in one piece.
  many_vfpgas = {
    directory = "16_many_vfpgas";
    boards = [ "v80" ];
    services.vfpgas = 15;
    optimize = true;
    monolithic = true;
  };
  packet_sniffer = {
    directory = "11_packet_sniffer";
    boards = [ "u280" ];
    services = {
      hostStreams = 0;
      cardMemory = 1;
      rdma = true;
      sniffer = true;
    };
    optimize = true;
    # conversion.cpp uses uint64_t without including <cstdint>, which newer
    # GCC versions no longer pull in through other headers.
    swPostPatch = ''
      sed -i '1i #include <cstdint>' examples/11_packet_sniffer/sw/src/conversion.cpp
    '';
  };
  # Coyote compiles SpinalHDL kernels with sbt during the Vivado build, which
  # downloads dependencies. coyote-nix generates the Verilog beforehand in a
  # fixed-output derivation, so each kernel needs the hash of its Verilog.
  spinal_hdl = {
    directory = "12_spinal_hdl";
    boards = bothBoards;
    services.hostStreams = 2;
    spinalKernels.VectorAdder = "sha256-jyllk3ZpWC2kcnp48VpgCT5LktQl98X5KKYRYVEjJ74=";
  };
}
