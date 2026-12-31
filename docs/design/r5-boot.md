# R5 boot composition

On the V80, an R5 firmware change should not rebuild the FPGA hardware. coyote-nix keeps three packages apart:

- the hardware platform: an implemented build with a base PDI and its platform contract;
- the firmware: an ELF built and checked against that contract;
- the boot package: Bootgen combines the two into the PDI you deploy.

The firmware and the platform meet only through the platform contract: the Xilinx version, core, TCM ranges, entry point, memory layout and boot state. Its hash must be the same in both.

The firmware check proves the ELF's shape and bounds: freestanding, soft-float Arm, inside TCM. It does not prove that the hardware gives the R5 its TCM, or that the board boots.

The boot package accepts one layout only: the base PDI, then one `core=r5-0` ELF in subsystem `0x1c000000` with `delay_handoff`. Callers cannot add cores, partitions or paths. Before Bootgen runs, it checks every input again, and it records their hashes.
