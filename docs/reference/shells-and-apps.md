# Shells and apps

The simple interface. Pick a board and services to get a shell. Give a Coyote project to get an app. Both call the [staged packages](staged-packages.md).

## mkCoyoteShell

```nix
coyote-nix.lib.mkCoyoteShell {
  inherit pkgs;
  site = site.lib.mkXilinxContext { inherit pkgs system; };
  board = "v80";            # or "u280"
  services.hostStreams = 2;
}
```

`site` holds the Xilinx facts: `xilinxShareRoot`, optional `xilinxShell`, and `boards.<board>.xilinxVersion`. Other arguments (`static`, `floorplan`, `optimize`, `strict`, `cmakeFlags`) are described in [`lib/mkCoyoteShell.nix`](../../lib/mkCoyoteShell.nix).

Equal requests give the same derivation, so projects that ask for the same shell share it. `shell.coyoteShell` describes it.

### Services

| Service | Default | Coyote settings |
| --- | --- | --- |
| `hostStreams` | 1 | `EN_STRM`, `N_STRM_AXI` (0 disables) |
| `cardMemory` | 0 | `EN_MEM`, `N_CARD_AXI` (0 disables) |
| `rdma` | false | `EN_RDMA` (U280) |
| `tcp` | false | `EN_TCP` (U280) |
| `sniffer` | false | `EN_SNIFFER` |

`mkCoyoteShell` builds one vFPGA with one configuration. Unknown services fail during evaluation.

## mkCoyoteApp

```nix
coyote-nix.lib.mkCoyoteApp { inherit shell; name = "my-app"; src = ./hw; }
```

`src` is a Coyote project ([getting started](../getting-started.md#2-build-your-own-shell-and-app)). The app takes every setting from the shell. Set `requiresVitisHls = false` for an app without HLS kernels. See [`lib/mkCoyoteApp.nix`](../../lib/mkCoyoteApp.nix) for the rest.

## Coyote examples

`legacyPackages.<system>.examples.<board>.<example>` builds an example of Coyote's `examples/`. It has the host program in `bin/`, and `app/` and `shell/`. `.sw`, `.app` and `.shell` build one part. `shells.<name>` builds a shell by name, such as `strm2`.

The example list and the services of each are in [`lib/coyoteExamples.nix`](../../lib/coyoteExamples.nix). `nix run .#test-examples` builds them all.
