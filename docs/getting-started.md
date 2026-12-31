# Getting started

Hardware builds need the site's Xilinx installation in the Nix build sandbox. Pass `--option extra-sandbox-paths /share/xilinx` (or the site's path), or set `extra-sandbox-paths` in the host's Nix configuration. A stage fails early when it cannot see the installation.

## 1. Build a Coyote example

```sh
nix build .#examples.u280.hello_world -o hello     # host program, app and shell
nix build .#examples.u280.hello_world.app          # the app only
nix build .#examples.u280.shells.strm2             # a shell by name
```

`hello/bin/hello_world` is the host program. `hello/shell` and `hello/app` are the images. See the [example list](reference/shells-and-apps.md#coyote-examples).

## 2. Build your own shell and app

Start from the flake in the [README](../README.md#use-it-in-a-flake). It follows coyote-nix's nixpkgs and site, so its shells match the tested ones. For another site, set `inputs.coyote-nix.inputs.site.follows = "my-site";` ([site shape](reference/shells-and-apps.md#site)).

The app's `src` is a Coyote hardware project: a `CMakeLists.txt` that calls `load_apps()` and `create_hw()`, and the `vfpga_top.svh` it loads. The app takes every setting from the shell. It must drive or tie off each interface the shell's [services](reference/shells-and-apps.md#services) create.

```sh
nix build .#shell -o shell
nix build .#app -o app
```

`shell/bitstreams/cyt_top.bit` (`.pdi` on the V80) is the full image. `app/bitstreams/config_0/vfpga_c0_0.bin` (`.pdi`) is the app's partial image. `metadata/validation.json` holds the timing result of each.

## 3. Load them on a board

On the board host:

```sh
nix run .#deploy-hw -- --board v80 shell/bitstreams/cyt_top.pdi
nix run .#reconfigure-app -- --vfpga 0 app/bitstreams/config_0/vfpga_c0_0.pdi
```

`deploy-hw` claims the board with fpgahog, keeps the claim when it succeeds and prints the release command. Run `claim` first to hold the board across several deployments. Add `--dry-run` to any board tool to see what it would run. See [tools](reference/tools.md#board-tools).

## 4. Check without a board

```sh
nix flake check --option extra-sandbox-paths /share/xilinx
```

This evaluates the shell and app graphs, runs the tool and policy tests and checks formatting. It builds no FPGA image.
