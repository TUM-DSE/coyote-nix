# R5 and A72

The V80 has two Arm processors on the card: the Cortex-R5 (RPU) and the Cortex-A72 (APU). coyote-nix builds their software apart from the FPGA hardware, so a firmware change does not rebuild the hardware ([design](../design/r5-boot.md)).

## mkCoyoteR5FirmwarePackage

Builds a freestanding R5 firmware tree with the Vitis R5 compiler and checks the ELF.

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `pname`, `src` | required | `tools` from `mkTools` |
| `platformContract` | required | the platform's contract, `api = "coyote.v80-r5-platform/v1"`: Xilinx version, `psv_cortexr5_0` / `r5-0`, TCM ranges, entry, vector and status layout, required symbols, stack symbols, boot state |
| `firmwareAbi` | required | firmware ABI name, part of the firmware ID |
| `runtimeIdentity` | `null` | 64 hex digits the firmware also publishes through hardware |
| `makeTarget` | `"all"` | |
| `elfPath`, `mapPath` | `build/r5.elf`, `build/r5.map` | outputs of the make run |
| `extraMakeFlags`, `extraAttrs`, `version` | | |

Output: `firmware/r5.elf` and `.map`, `analysis/` (readelf, symbols, sizes, disassembly) and `metadata/` (`firmware.json`, `firmware-id`, the contract, the ELF report, hashes). The check rejects dynamic, relocated, hard-float, non-Arm and out-of-TCM ELFs.

## mkCoyoteR5BootPackage

Combines a hardware platform package and a firmware package into one PDI with Bootgen.

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `pname` | required | |
| `platformPackage` | required | has `coyoteR5Platform`: `api = "coyote-nix.v80-r5-platform/v1"`, `basePdi`, `metadata`, `contract`, `platformId`, `platformContractId`, `xilinxVersion`, `subsystemId = "0x1c000000"` |
| `firmwarePackage` | required | from `mkCoyoteR5FirmwarePackage`, with the same `platformContractId` |
| `version`, `extraAttrs` | | |

Output: `bitstreams/cyt_top.pdi`, the BIF and its inputs in `composition/`, hashes and a deployment ID in `metadata/`. `coyote-r5-bif` (`tools.r5-bif`) renders and checks the BIF on its own.

## V80 A72

| Function | Result |
| --- | --- |
| `mkCoyoteV80ApuSoftware { pkgs, coyoteRoot; }` | A72 software from Coyote's `fw/apu_v80`: `firstLight`, `tfa`, `uboot`, `boardDtb`, `kernel`, `linuxDtb`, `a72Vfpga`, `busybox`, `initramfs`, `linux`, `bootTool`. Built with nixpkgs' AArch64 cross toolchain. Optional: `xilinxRelease`, `tfaHash`, `ubootHash`, `linuxHash`. |
| `mkCoyoteV80ApuBootImage { pkgs, tools, hw, software, xilinxVersion; }` | recombines `hw/bitstreams/cyt_top_base.pdi` with the board DTB, TF-A and U-Boot. Bitgen does not run again. Optional: `r5Elf` (relative to `hw`), `xilinxShell`. |
| `mkCoyoteV80ApuQemu { pkgs, software; }` | `runner`, `firstLightTest`, `bootTest` on QEMU's Versal virt machine. No PLM, so no TF-A. Optional: `vfpgaMock`, `mailboxExchanges`. |
| `mkCoyoteV80ApuApplication { pkgs, site, name, vfpgaSource; }` | a vFPGA app built in one piece with Coyote example 14 and the A72 enabled. Returns `{ hw, bootImage, software, hwSource }`. `cmakeSettings` adds `set(NAME VALUE)` lines, such as `{ EN_APU_DIRECT_CTRL = 1; }`. |

The flake has these ready for the default site under `legacyPackages.<system>.v80Apu`:

```sh
nix build .#v80Apu.linux             # Image, Linux DTB, initramfs
nix build .#v80Apu.qemu.bootTest     # boot test on QEMU, no board
nix build .#v80Apu.bootImage         # example 14 with the A72 boot chain (Vivado)
nix run .#v80Apu.bootTool -- --help  # push Linux over PCIe and boot it
```

`v80Apu.mkApplication` and `v80Apu.mkShellBootImage { shell; }` use the default site.
