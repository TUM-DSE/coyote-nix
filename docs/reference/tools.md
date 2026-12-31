# Tools and dev shells

## mkTools

```nix
tools = coyote-nix.lib.mkTools {
  inherit pkgs;
  coyoteRoot = coyote-nix.lib.defaultCoyote;
  xilinxShareRoot = "/share/xilinx";
};
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `coyoteRoot`, `xilinxShareRoot` | required | |
| `fpgaNixLib` | flake: `fpga-nix.lib` | `./lib` importers must pass it |
| `fpgahogPackage` | flake: the pinned fpgahog | for `claim` and `deploy-hw`; `null` omits it |
| `boardFacts` | flake: the site's `lib.hosts` | facts the board tools look up with `--board` |
| `extraRuntimeInputs` | `[ ]` | added to every tool, such as the site's `xilinx-shell` |
| `toolDataOverlay` | `null` | `{ version; root; }`: a vendor tool-data overlay for every Xilinx wrapper |
| `platforms` | Linux | `meta.platforms` |

| Attribute | Program | Meaning |
| --- | --- | --- |
| `claim` | `claim` | hold an fpgahog claim on a board |
| `deploy-hw` | `deploy-hw` | program a full image and load the driver |
| `program-cli` | `program-cli` | program an image over JTAG with Vivado |
| `hot-reset` | `hot-reset` | PCIe hot reset and rediscovery (fpga-nix) |
| `insert-driver`, `unload-driver` | same | load or unload the Coyote driver for one endpoint |
| `reconfigure-app` | `reconfigure-app` | load an app partial through the active driver |
| `set-hugepages` | `set-hugepages` | set `vm.nr_hugepages` (default `FPGA_NIX_HUGEPAGES` or 1024) |
| `checkXilinxEnv` | `check-xilinx-env` | print Vivado, hugepages and PCI facts |
| `gen-verible-filelist` | same | `verible.filelist` from tracked HDL |
| `vivado`, `hw_server`, `vitis_hls` | same | Xilinx wrappers (fpga-nix) |
| `embedded` (also `armr5`, `bootgen`, `xsdb`) | | Bootgen, XSDB and the Arm R5 toolchain (fpga-nix) |
| `r5-elf-check`, `r5-bif` | `coyote-r5-elf-check`, `coyote-r5-bif` | [R5](r5-and-apu.md) checks |
| `all` | | the list of the above, for a dev shell |

The Xilinx wrappers pick the installation by `COYOTE_NIX_XILINX_VERSION`, with no fallback.

## Board tools

Every board tool takes `--dry-run`: it runs the read-only checks and prints each command that would change the host or the board. `--help` lists the flags.

| Tool | Usage |
| --- | --- |
| `claim` | `claim [--board B] [--expiry never\|4h\|<date>]`, `claim release --token T`, `claim status [--board B]` |
| `deploy-hw` | `deploy-hw [options] image.bit\|image.pdi` |
| `insert-driver` | `insert-driver [--board B] [--driver KO \| KO] [image_hint]` |
| `unload-driver` | `unload-driver [--board B]` |
| `program-cli` | `program-cli [--board B] image.bit\|image.pdi` (or `FPGA_BITSTREAM`) |
| `hot-reset` | `hot-reset [--board B] [--rescan endpoint\|root-port] [--no-root-port-retry] [bdf]` |
| `reconfigure-app` | `reconfigure-app [--device N] [--vfpga N] [--dry-run] image.bin\|image.pdi` |

`claim` prints a new claim's token on stdout. If you already hold the board, it prints nothing. `claim status` prints `alias=`, `bdf=`, `holder=` and `token=` lines.

`deploy-hw` options:

| Option | Meaning |
| --- | --- |
| `--driver KO` | driver module (`COYOTE_DRIVER_KO`); default: the site's driver package for this host |
| `--no-driver` | stop after programming, rediscovery and hugepages |
| `--no-claim` | do not claim the board |
| `--release` | also release a claim `deploy-hw` made, on success |
| `--claim-expiry E` | expiry of a new claim: `never` (default), `4h` or a date. `--hog[=E]` is the same. |
| `--timeout S`, `--program-timeout S` | time limits |
| `--program-cmd 'CMD ...'` | programming command instead of `program-cli` |
| `-v`, `-vv` | more output |

`reconfigure-app` loads an app partial into a programmed shell through its loaded driver. See [deployment](../design/deployment.md) for what the tools check.

## Board facts

With `--board <name>`, the tools look up the FPGA of this host (`COYOTE_HOST_NAME`, or the short host name) in the board facts. A flag or variable wins over a looked-up value.

| Fact | Flag | Variables |
| --- | --- | --- |
| board | `--board` | `COYOTE_NIX_BOARD` (sets `FDEV_NAME`) |
| endpoint | `--bdf` | `FPGA_BDF` |
| driver platform | `--target-platform` | `TARGET_PLATFORM`, `COYOTE_NIX_TARGET_PLATFORM` |
| part | `--part-hint` | `FPGA_PART_HINT` |
| root port | `--root-port` | `FPGA_ROOT_PORT` |
| rescan method | `--rescan` | `FPGA_NIX_HOT_RESET_RESCAN_METHOD` |
| JTAG target | `--jtag-target` | `FPGA_JTAG_TARGET` |
| hw_server port | `--hw-server-port` | `FPGA_NIX_HW_SERVER_PORT`, `COYOTE_NIX_HW_SERVER_PORT`, `HW_SERVER_PORT` |
| UARTs | `--uarts` | `COYOTE_NIX_UARTS` |
| other FPGAs | `--other-fpgas` | `COYOTE_NIX_OTHER_FPGAS` (`bdf[=expected-driver] ...`) |

Each tool prints the values it uses and where they came from. The `hw_server` port defaults to 3121 on the U280 and 3122 on the V80. `program-cli` refuses an `hw_server` already running on its port. Its log is `HW_SERVER_LOG`, else `$XDG_RUNTIME_DIR/hw_server-<port>.log`.

## mkCoyoteDevShell

```nix
coyote-nix.lib.mkCoyoteDevShell {
  inherit pkgs tools coyoteRoot;
  withXilinx = true;
  board = site.lib.boards.u280;
  xilinxShell = xilinx.xilinxShell;
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `coyoteRoot` | required | |
| `withXilinx` | `false` | add `tools.all` and the Xilinx shell hook |
| `xilinxShell` | `null` | the site's `xilinx-shell`; without it the host `PATH` must have one |
| `board` | `null` | board attrset with `board`, `coyotePlatform`, `targetPlatform`, `partHint`, `xilinxVersion` |
| `fdevName`, `coyotePlatform`, `targetPlatform`, `xilinxVersion`, `fpgaPartHint` | from `board` | single fields |
| `driverPackage` | `null` | exported as `COYOTE_DRIVER_PACKAGE` |
| `sim` | `{ }` | xdb simulation defaults (`top`, `simset`, `mode`, `session`, ...) |
| `packages`, `shellHook`, `fpgahogPackage` | | extras |

The shell exports the board fields (`FDEV_NAME`, `TARGET_PLATFORM`, ...) and `COYOTE_NIX_BUILD_ROOT` (`<repo>/.build`). Entering it never claims hardware.
