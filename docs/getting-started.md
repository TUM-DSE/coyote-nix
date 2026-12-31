# Getting started

Hardware builds need the Xilinx installation in the Nix build sandbox. Pass `--option extra-sandbox-paths /share/xilinx`, or set `extra-sandbox-paths` in the host's Nix configuration.

## 1. Build a Coyote example

```sh
nix build .#examples.u280.hello_world -o hello     # host program, app and shell
nix build .#examples.u280.hello_world.app          # the app only
nix build .#examples.u280.shells.strm2             # a shell by name
```

`hello/bin/hello_world` is the host program. `hello/shell` and `hello/app` are the images.

## 2. Build your own shell and app

Start from the flake in the [README](../README.md#use-it-in-a-flake). The app's `src` is a Coyote project: a `CMakeLists.txt` that calls `load_apps()` and `create_hw()`, and its `vfpga_top.svh`. The app must drive or tie off every interface of the shell's [services](reference/shells-and-apps.md#services).

```sh
nix build .#shell -o shell
nix build .#app -o app
```

The full image is `shell/bitstreams/cyt_top.bit` (`.pdi` on the V80). The app's partial image is `app/bitstreams/config_0/vfpga_c0_0.bin` (`.pdi`). Each has `metadata/validation.json` with its timing result.

## 3. Load them on a board

On the board host:

```sh
nix run .#deploy-hw -- --board v80 shell/bitstreams/cyt_top.pdi
nix run .#reconfigure-app -- --vfpga 0 app/bitstreams/config_0/vfpga_c0_0.pdi
```

`deploy-hw` claims the board with fpgahog and prints the release command. Add `--dry-run` to see what a tool would do. See [board tools](reference/tools.md#board-tools).

## 4. Check without a board

```sh
nix flake check --option extra-sandbox-paths /share/xilinx
```

This evaluates the builds and runs the tests. It builds no FPGA image.
