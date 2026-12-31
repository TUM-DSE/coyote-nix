# R5 and A72

The V80 has two Arm processors, the Cortex-R5 and the Cortex-A72. Their software builds apart from the hardware.

## mkCoyoteR5FirmwarePackage

Builds R5 firmware with the Vitis R5 compiler and checks the ELF against the platform's contract.

| Argument | Meaning |
| --- | --- |
| `tools`, `pname`, `src` | `tools` from [`mkTools`](tools.md#mktools); `src` is a make project |
| `platformContract` | the hardware platform's contract: TCM ranges, entry point, memory layout |
| `firmwareAbi` | firmware ABI name, part of the firmware ID |
| `runtimeIdentity` | optional: 64 hex digits the firmware also reports through hardware |
| `extraMakeFlags`, `extraAttrs` | additions to the build |

The package has `firmware/r5.elf`, `analysis/` and `metadata/firmware-id`. The check rejects ELFs that are not freestanding soft-float Arm code inside TCM. See [`lib/mkCoyoteR5FirmwarePackage.nix`](../../lib/mkCoyoteR5FirmwarePackage.nix).

`mkCoyoteR5BootPackage` combines a hardware platform and a firmware into one PDI with Bootgen. The two must share the same contract.

## A72

`mkCoyoteV80ApuSoftware { pkgs, coyoteRoot; }` builds the A72 software of Coyote's `fw/apu_v80`: TF-A, U-Boot, Linux, an initramfs and the boot tool. `mkCoyoteV80ApuApplication { pkgs, site, name, vfpgaSource; }` builds a vFPGA app with the A72 enabled and returns `{ hw, bootImage, software, hwSource }`. `cmakeSettings` adds Coyote settings, such as `{ EN_APU_DIRECT_CTRL = 1; }`.

The flake has them ready for the default site:

```sh
nix build .#v80Apu.linux             # Image, Linux DTB, initramfs
nix build .#v80Apu.qemu.bootTest     # boot test on QEMU, no board
nix build .#v80Apu.bootImage         # Coyote example 14 with the A72 boot chain
nix run .#v80Apu.bootTool -- --help  # push Linux over PCIe and boot it
```

The other A72 functions are in `lib/mkCoyoteV80Apu*.nix`.
