# Shells and apps

The simple interface. Pick a board and services to get a shell. Give a Coyote project to get an app. Both build on the [staged packages](staged-packages.md).

## mkCoyoteShell

```nix
coyote-nix.lib.mkCoyoteShell {
  inherit pkgs;
  site = site.lib.mkXilinxContext { inherit pkgs system; };
  board = "v80";
  services.hostStreams = 2;
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs` | required | nixpkgs |
| `site` | required | the site's Xilinx facts ([shape](#site)) |
| `board` | required | `"u280"` or `"v80"` |
| `services` | `{ }` | see [services](#services) |
| `static` | `"prebuilt"` | `"prebuilt"`: Coyote's shipped static layer. `"source"`: build it with the site's Vivado (U280 only). |
| `floorplan` | `null` | vFPGA floorplan file (`FPLAN_PATH`). `null`: the U280 default from `lib/floorplans/`, or Coyote's `10_app_reconfiguration` V80 floorplan. |
| `optimize` | `false` | Coyote's `BUILD_OPT`: slower, more thorough place and route |
| `strict` | `false` | fail the build when validation fails ([validation](../design/validation.md)) |
| `cmakeFlags` | `[ ]` | further Coyote settings, such as clocks. Service, `BUILD_OPT` and `FPLAN_PATH` flags are refused. |
| `tools`, `coyoteRoot` | flake: from the site and the pinned Coyote | `./lib` importers must pass them |
| `version` | `"0.1.0"` | package version |

The result is the shell from [`mkCoyoteShellPackage`](staged-packages.md#mkcoyoteshellpackage) with two more attributes:

| Attribute | Meaning |
| --- | --- |
| `coyoteShell` | `api = "coyote-nix.shell/v1"`, `board`, `name`, `services` (with defaults), `settings` (Coyote's names), `floorplan`, `static`, `optimize`, and the `pkgs`, `tools`, `coyoteRoot`, `site` it was built with |
| `hwSource` | the generated Coyote project of the shell |

The shell's vFPGA holds a placeholder app that loops streams back. Equal requests from different projects give the same derivation, named `coyote-shell-<board>-<services>` (plus `-opt`, and a hash for custom floorplans, flags or static layers).

### Services

| Service | Default | Coyote settings |
| --- | --- | --- |
| `hostStreams` | 1 | `EN_STRM`, `N_STRM_AXI` (0 disables) |
| `cardMemory` | 0 | `EN_MEM`, `N_CARD_AXI` (0 disables) |
| `rdma` | false | `EN_RDMA` |
| `tcp` | false | `EN_TCP` |
| `sniffer` | false | `EN_SNIFFER`, delivering to vFPGA 0 |
| `vfpgas` | 1 | `N_REGIONS` |
| `configurations` | 1 | `N_CONFIG` |

`mkCoyoteShell` builds one vFPGA with one configuration. The V80 has no networking. Other values and unknown services fail during evaluation. Only networking needs Vitis HLS.

## mkCoyoteApp

```nix
coyote-nix.lib.mkCoyoteApp { inherit shell; name = "my-app"; src = ./hw; }
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `shell` | required | a shell from `mkCoyoteShell` |
| `name` | required | app name; the package is `coyote-app-<board>-<name>` |
| `src` | required | Coyote project: `CMakeLists.txt` calling `load_apps()` and `create_hw()`, and its `vfpga_top.svh` sources |
| `nativeBuildInputs` | `[ ]` | tools for the app's own generators |
| `requiresVitisHls` | `true` | set `false` for an app without HLS kernels |
| `cmakeFlags` | `[ ]` | app settings |
| `strict` | `false` | fail when validation fails |
| `version` | `"0.1.0"` | package version |

The result is the app from [`mkCoyoteAppPackage`](staged-packages.md#mkcoyoteapppackage), plus `shell` and `coyoteApp` (`api`, `name`, `board`). The shell's settings override the app's `CMakeLists.txt`.

## Coyote examples

`legacyPackages.<system>.examples.<board>` builds Coyote's `examples/` for every board of the site:

| Attribute | Contents |
| --- | --- |
| `<example>` | `bin/` (host program), `app/` and `shell/` |
| `<example>.sw` | the host program, `bin/<example>` |
| `<example>.app`, `<example>.shell` | the app and the shell it needs |
| `<example>.hw` | the one-piece hardware build, for examples marked monolithic below |
| `shells.<name>` | each shell the examples need, such as `strm2` or `strm1-mem1-opt` |

| Example | Boards | Notes |
| --- | --- | --- |
| `hello_world`, `hls_vadd`, `user_interrupts`, `perf_fpga`, `multithreading`, `spinal_hdl` | both | |
| `multitenancy` | both | monolithic (four vFPGAs) |
| `perf_rdma`, `packet_sniffer` | U280 | networking |
| `aurora_loopback` | U280 | monolithic; needs two cabled cards |
| `app_reconfiguration` | V80 | monolithic (two configurations); switched from the U55C to the V80 |
| `amc_ping`, `apu_linux`, `dcmac`, `many_vfpgas` | V80 | monolithic |
| `reconfigure_shell`, `gpu_p2p` | both | host program only; `gpu_p2p` uses nixpkgs' ROCm |

Each example declares its services in `lib/coyoteExamples.nix`. Evaluation fails when they no longer match its `CMakeLists.txt`. `spinal_hdl`'s Verilog is a fixed-output derivation, so a changed kernel needs a new hash there.

`coyote-nix.lib.mkCoyoteExamples { pkgs, site; }` builds them for another site. Optional: `examples` (names), `extraExamples`, `coyoteRoot`, `strict`, `amdGpuTargets`. `mkCoyoteExampleSoftware { pkgs, coyoteRoot, name, directory; }` builds one host program.

## Site

A site is a flake with `lib.mkXilinxContext { pkgs, system }` and, for the board tools, `lib.hosts`:

```nix
{
  xilinxShareRoot = "/share/xilinx";       # required
  xilinxShell = <derivation>;              # optional FHS shell for the tools
  boards.u280.xilinxVersion = "2023.2";    # one entry per board
  boards.v80.xilinxVersion = "2025.1";
}
```

Boards without a coyote-nix profile are skipped. `lib.hosts` holds the [board facts](tools.md#board-facts) per host.
