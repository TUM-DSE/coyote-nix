# Tools

## mkTools

```nix
tools = coyote-nix.lib.mkTools {
  inherit pkgs;
  coyoteRoot = coyote-nix.lib.defaultCoyote;
  xilinxShareRoot = "/share/xilinx";
};
```

| Argument | Meaning |
| --- | --- |
| `boardFacts` | the board facts per host (default: the site input's `lib.hosts`) |
| `extraRuntimeInputs` | added to every tool, such as the site's `xilinx-shell` |
| `toolDataOverlay` | `{ version; root; }`: a vendor tool-data overlay for the Xilinx wrappers |
| `platforms` | `meta.platforms` (default: Linux) |

All arguments: [`lib/mkTools.nix`](../../lib/mkTools.nix).

The result has the board tools below, `set-hugepages`, `checkXilinxEnv`, the Xilinx wrappers (`vivado`, `hw_server`, `vitis_hls`, `embedded`) and `all`, a list of them for a dev shell. The wrappers pick the Xilinx version by `COYOTE_NIX_XILINX_VERSION`.

## Board tools

| Tool | Usage |
| --- | --- |
| `claim` | `claim [--board B]`, `claim release --token T`, `claim status` |
| `deploy-hw` | `deploy-hw [--board B] [--driver KO] [--no-driver] image.bit\|image.pdi` |
| `insert-driver` | `insert-driver [--board B] [--driver KO]` |
| `unload-driver` | `unload-driver [--board B]` |
| `program-cli` | `program-cli [--board B] image.bit\|image.pdi` |
| `hot-reset` | `hot-reset [--board B] [bdf]` |
| `reconfigure-app` | `reconfigure-app [--vfpga N] image.bin\|image.pdi` |

Every tool takes `--dry-run`, which prints what it would change, and `--help`.

`deploy-hw` unloads the driver, programs a full image, resets PCIe, sets hugepages and loads the driver. It claims the board with fpgahog first and keeps the claim on success. `reconfigure-app` loads an app partial into the running shell. See [boards](../design/boards.md) for what the tools check.

### Board facts

With `--board <name>`, a tool looks up this host's FPGA in the board facts: PCIe endpoint, root port, driver platform, JTAG target, `hw_server` port. A flag such as `--bdf` wins over a looked-up value. Each tool prints the values it uses.

## mkCoyoteDevShell

```nix
coyote-nix.lib.mkCoyoteDevShell {
  inherit pkgs tools coyoteRoot;
  withXilinx = true;
  board = site.lib.boards.u280;
  xilinxShell = xilinx.xilinxShell;
}
```

| Argument | Meaning |
| --- | --- |
| `withXilinx` | add `tools.all` and the Xilinx setup |
| `board` | a board of the site; exports `FDEV_NAME`, `TARGET_PLATFORM` and the Xilinx version |
| `xilinxShell` | the site's `xilinx-shell` |
| `packages`, `shellHook` | as for `mkShell` |
| `sim` | defaults for `xdb sim`: `top`, `simset`, `mode`, `session`, `projectName`, `workspaceSuffix` |

Entering the shell never claims hardware. All arguments: [`lib/mkCoyoteDevShell.nix`](../../lib/mkCoyoteDevShell.nix).

## Drivers

The flake builds the Coyote kernel driver from its `coyote` input, the same Coyote as the images.

```nix
coyote-nix.lib.mkCoyoteDriverPackages {
  inherit pkgs coyoteRoot;
  driverKernels = xilinx.driverKernels;
  targetPlatforms = xilinx.targetPlatforms;
}
```

`xilinx` is the site's `mkXilinxContext` result. There is one package per host and platform, `coyote-driver-<targetPlatform>-<hostName>`, with the platform's isolated driver. `driverVariant = "legacy"` builds `coyote_driver` instead. `mkCoyoteDriverPackage` builds one driver. `mkCoyoteDriverChecks` tests a driver source without a device. See [`lib/mkCoyoteDriverPackages.nix`](../../lib/mkCoyoteDriverPackages.nix).
